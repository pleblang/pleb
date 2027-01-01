#!/usr/bin/env bash
# Native macOS ARM64 verification suite for pleb.
#
#   scripts/check-macos-native.sh /path/to/pleb
set -euo pipefail

if [[ $# -ne 1 ]]; then
    echo "usage: $0 <compiler>" >&2
    exit 2
fi

COMPILER=$(cd "$(dirname "$1")" && pwd -P)/$(basename "$1")
test -x "$COMPILER"
TMP=$(mktemp -d "${TMPDIR:-/tmp}/pleb-mac-native.XXXXXXXX")
trap 'rm -rf "$TMP"' EXIT

echo "=== [1/7] Compiler signature, version & check --std ==="
codesign -v "$COMPILER"
VER=$("$COMPILER" --version)
printf '%s\n' "$VER"
grep -q 'target: macos-aarch64' <<< "$VER"
"$COMPILER" check --std
echo "  [ok] codesign, version & check --std"

echo "=== [2/7] std/os native macOS checks ==="
mkdir -p "$TMP/os-work"
cat > "$TMP/mac_os.pleb" <<'PLEB'
import std/os
import std/path
import std/str
import std/testing

func main() err {
    t := testing::new("mac_os")
    args, aerr := os::args()
    testing::assert_noerr(&mut t, "args", aerr)
    workdir := args[0].clone()

    p := os::getpid()
    testing::assert_true(&mut t, "pid > 0", p > 0)

    ev, ee := os::getenv("PLEB_MAC_TEST_VAL")
    testing::assert_noerr(&mut t, "getenv set", ee)
    ev_ok  := false
    got_ev := ""
    if ev.is_some {
        ev_ok = true
        got_ev = ev.value
    }
    testing::assert_true(&mut t, "getenv is_some", ev_ok)
    testing::assert_eq_str(&mut t, "getenv value", got_ev, "hello-mac-λ")

    eq_ev, eee := os::getenv("PLEB_MAC_EQUALS")
    testing::assert_noerr(&mut t, "getenv equals", eee)
    eq_ok  := false
    got_eq := "WRONG"
    if eq_ev.is_some {
        eq_ok = true
        got_eq = eq_ev.value
    }
    testing::assert_true(&mut t, "getenv equals is_some", eq_ok)
    testing::assert_eq_str(&mut t, "getenv equals value", got_eq, "a=b=c")

    miss_ev, mee := os::getenv("PLEB_MAC_MISSING_XYZ_999")
    testing::assert_noerr(&mut t, "getenv missing", mee)
    testing::assert_true(&mut t, "getenv missing is_none", !miss_ev.is_some)
    testing::assert_eq_str(&mut t, "getenv_or fallback", os::getenv_or("PLEB_MAC_MISSING_XYZ_999", "fb"), "fb")

    env_all, eae := os::environ()
    testing::assert_noerr(&mut t, "environ", eae)
    saw_key := false
    for entry in env_all {
        if entry == "PLEB_MAC_TEST_VAL=hello-mac-λ" { saw_key = true }
    }
    testing::assert_true(&mut t, "environ contains test var", saw_key)

    fpath   := path::join(workdir.clone(), "data.bin")
    payload := "abc0123456789".bytes()
    we      := os::write_bytes(fpath.clone(), payload.clone())
    testing::assert_noerr(&mut t, "write_bytes", we)
    st, sze := os::stat(fpath.clone())
    testing::assert_noerr(&mut t, "stat", sze)
    testing::assert_eq_int(&mut t, "stat size eq", st.size, payload.len())

    f, foe := os::open(fpath.clone())
    testing::assert_noerr(&mut t, "os::open", foe)
    fst, fsze := os::file_stat(&f)
    testing::assert_noerr(&mut t, "file_stat", fsze)
    testing::assert_eq_int(&mut t, "file_stat size eq", fst.size, payload.len())
    pos, pse := os::seek(&f, 3, os::seek_set())
    testing::assert_noerr(&mut t, "seek set", pse)
    testing::assert_eq_int(&mut t, "seek pos", pos, 3)
    tail, rde := os::read_all(&f)
    testing::assert_noerr(&mut t, "read_all", rde)
    tail_s, tse := str::from_bytes(tail)
    testing::assert_noerr(&mut t, "tail utf8", tse)
    testing::assert_eq_str(&mut t, "tail match", tail_s, "0123456789")
    ce := os::close(&mut f)
    testing::assert_noerr(&mut t, "close", ce)

    ap, ape := os::open_file(fpath.clone(), os::o_wronly() + os::o_append(), 420)
    testing::assert_noerr(&mut t, "open append", ape)
    aw := os::write_all(&ap, "XYZ".bytes())
    testing::assert_noerr(&mut t, "append write_all", aw)
    ace := os::close(&mut ap)
    testing::assert_noerr(&mut t, "append close", ace)
    st2, sz2e := os::stat(fpath)
    testing::assert_noerr(&mut t, "stat after append", sz2e)
    testing::assert_eq_int(&mut t, "stat size after append", st2.size, payload.len() + 3)

    che := os::chdir(workdir)
    testing::assert_noerr(&mut t, "chdir", che)

    return testing::finish(&t)
}
PLEB
"$COMPILER" build -O2 "$TMP/mac_os.pleb" -o "$TMP/mac_os"
PLEB_MAC_TEST_VAL="hello-mac-λ" PLEB_MAC_EQUALS="a=b=c" "$TMP/mac_os" "$TMP/os-work"
echo "  [ok] std/os"

echo "=== [3/7] std/net native BSD sockets & kqueue poller ==="
cat > "$TMP/mac_net.pleb" <<'PLEB'
import std/bytes
import std/net
import std/sync
import std/testing

func close_both(conn: &mut net::TcpConn, listener: &mut net::TcpListener, problem: err) err {
    c1 := net::tcp_close(conn)
    c2 := net::close_listener(listener)
    ok1 := c1 == noerr
    ok2 := c2 == noerr
    if !ok1 || !ok2 { return problem }
    return problem
}

func tcp_echo_worker(listener: net::TcpListener) err {
    conn, aerr := net::accept(&listener)
    if aerr != noerr {
        c := net::close_listener(&mut listener)
        if c != noerr { return aerr }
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

func main() err {
    t := testing::new("mac_net")

    # TCP loopback + poll_fd
    l1, l1e := net::listen_tcp("127.0.0.1", 0)
    testing::assert_noerr(&mut t, "tcp listen", l1e)
    port1   := l1.port.clone()
    h1      := sync::spawn(tcp_echo_worker, l1)
    c1, c1e := net::dial_tcp("127.0.0.1", port1)
    testing::assert_noerr(&mut t, "tcp dial", c1e)
    msg := "ping-mac".bytes()
    testing::assert_noerr(&mut t, "tcp write", net::tcp_write_all(&c1, &msg))
    rev, pe := net::poll_fd(c1.fd.clone(), net::poll_in(), 2000)
    testing::assert_noerr(&mut t, "poll_fd", pe)
    testing::assert_true(&mut t, "poll_fd readable", rev > 0)
    echo, re := net::tcp_read_exact(&c1, msg.len())
    testing::assert_noerr(&mut t, "tcp read", re)
    testing::assert_eq_bytes(&mut t, "tcp echo match", &echo, &msg)
    testing::assert_noerr(&mut t, "tcp close", net::tcp_close(&mut c1))
    testing::assert_noerr(&mut t, "tcp worker join", h1.join())

    # UDP loopback
    u1, u1e := net::bind_udp("127.0.0.1", 0)
    u2, u2e := net::bind_udp("127.0.0.1", 0)
    testing::assert_noerr(&mut t, "udp bind 1", u1e)
    testing::assert_noerr(&mut t, "udp bind 2", u2e)
    upay := "udp-mac".bytes()
    sent, se := net::udp_send_to(&u1, "127.0.0.1", u2.port.clone(), upay.clone())
    testing::assert_noerr(&mut t, "udp send", se)
    testing::assert_eq_int(&mut t, "udp sent len", sent, upay.len())
    ugot, uip, uport, ure := net::udp_recv_from(&u2, 128)
    testing::assert_noerr(&mut t, "udp recv", ure)
    testing::assert_eq_bytes(&mut t, "udp payload", &ugot, &upay)
    testing::assert_eq_str(&mut t, "udp peer ip", uip, "127.0.0.1")
    testing::assert_true(&mut t, "udp peer port > 0", uport > 0)
    testing::assert_noerr(&mut t, "udp close 1", net::udp_close(&mut u1))
    testing::assert_noerr(&mut t, "udp close 2", net::udp_close(&mut u2))

    # kqueue-backed poller nonblocking accept/read/write
    el, ele := net::listen_tcp("127.0.0.1", 0)
    testing::assert_noerr(&mut t, "poller listen", ele)
    eport := el.port.clone()
    testing::assert_noerr(&mut t, "listener nonblock", net::set_listener_nonblocking(&el, true))
    ep, epe := net::poller_new()
    testing::assert_noerr(&mut t, "poller_new", epe)
    testing::assert_noerr(&mut t, "poller_add listener", net::poller_add(&ep, el.fd.clone(), net::epoll_in(), el.fd.clone()))
    ignored, has_empty, e_empty := net::accept_nb(&el)
    testing::assert_noerr(&mut t, "accept_nb empty", e_empty)
    testing::assert_true(&mut t, "accept_nb would_block", !has_empty && ignored.closed)

    cc, cce := net::dial_tcp("127.0.0.1", eport)
    testing::assert_noerr(&mut t, "poller client dial", cce)
    kmsg := "kq-ok".bytes()
    testing::assert_noerr(&mut t, "poller client write", net::tcp_write_all(&cc, &kmsg))
    evs1, e_w1 := net::poller_wait(&ep, 8, 2000)
    testing::assert_noerr(&mut t, "poller_wait accept", e_w1)
    testing::assert_true(&mut t, "poller saw listener", evs1.len() >= 1)
    srv, has_srv, e_ac := net::accept_nb(&el)
    testing::assert_noerr(&mut t, "accept_nb client", e_ac)
    testing::assert_true(&mut t, "accept_nb got conn", has_srv)
    testing::assert_noerr(&mut t, "poller_add client", net::poller_add(&ep, srv.fd.clone(), net::epoll_in(), srv.fd.clone()))
    evs2, e_w2 := net::poller_wait(&ep, 8, 2000)
    testing::assert_noerr(&mut t, "poller_wait read", e_w2)
    testing::assert_true(&mut t, "poller saw client", evs2.len() >= 1)
    got_k, wb, eof, e_rd := net::tcp_read_nb(&srv, 64)
    testing::assert_noerr(&mut t, "tcp_read_nb", e_rd)
    testing::assert_true(&mut t, "tcp_read_nb data", !wb && !eof)
    testing::assert_eq_bytes(&mut t, "tcp_read_nb payload", &got_k, &kmsg)
    testing::assert_noerr(&mut t, "poller_del client", net::poller_del(&ep, srv.fd.clone()))
    testing::assert_noerr(&mut t, "poller close client", net::tcp_close(&mut srv))
    testing::assert_noerr(&mut t, "poller close peer", net::tcp_close(&mut cc))
    testing::assert_noerr(&mut t, "poller close", net::poller_close(&mut ep))
    testing::assert_noerr(&mut t, "poller listener close", net::close_listener(&mut el))

    return testing::finish(&t)
}
PLEB
"$COMPILER" build -O2 "$TMP/mac_net.pleb" -o "$TMP/mac_net"
"$TMP/mac_net"
echo "  [ok] std/net"

echo "=== [4/7] std/task M:N scheduler, channels & task-aware TCP I/O ==="
cat > "$TMP/mac_task.pleb" <<'PLEB'
import std/bytes
import std/net
import std/sync
import std/task
import std/testing

func chan_sender(ch: channel<int>, v: int) err {
    return ch.send(v)
}

func close_both(conn: &mut net::TcpConn, listener: &mut net::TcpListener, problem: err) err {
    c1 := net::tcp_close(conn)
    c2 := net::close_listener(listener)
    ok1 := c1 == noerr
    ok2 := c2 == noerr
    if !ok1 || !ok2 { return problem }
    return problem
}

func task_echo_server(listener: net::TcpListener) err {
    conn, aerr := net::accept(&listener)
    if aerr != noerr {
        c := net::close_listener(&mut listener)
        if c != noerr { return aerr }
        return aerr
    }
    data, rerr := net::tcp_read(&conn, 64)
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

func main() err {
    t  := testing::new("mac_task")
    ch := sync::channel<int>(8)
    handles: list<handle<err>>
    for i := 1; i <= 8; i = i + 1 {
        handles.push(task::spawn(chan_sender, ch.clone(), i.clone()))
    }
    sum := 0
    for i := 0; i < 8; i = i + 1 {
        v, re := ch.recv()
        testing::assert_noerr(&mut t, "task chan recv", re)
        sum = sum + v
    }
    for handles.len() > 0 {
        hopt := handles.pop()
        if hopt.is_some {
            testing::assert_noerr(&mut t, "task chan join", hopt.value.join())
        }
    }
    testing::assert_eq_int(&mut t, "task chan sum", sum, 36)

    l, le := net::listen_tcp("127.0.0.1", 0)
    testing::assert_noerr(&mut t, "task tcp listen", le)
    port := l.port.clone()
    th   := task::spawn(task_echo_server, l)
    c, ce := net::dial_tcp("127.0.0.1", port)
    testing::assert_noerr(&mut t, "task tcp dial", ce)
    msg := "task-tcp-ok".bytes()
    testing::assert_noerr(&mut t, "task tcp write", net::tcp_write_all(&c, &msg))
    got, re := net::tcp_read_exact(&c, msg.len())
    testing::assert_noerr(&mut t, "task tcp read", re)
    testing::assert_eq_bytes(&mut t, "task tcp echo", &got, &msg)
    testing::assert_noerr(&mut t, "task tcp close", net::tcp_close(&mut c))
    testing::assert_noerr(&mut t, "task tcp join", th.join())

    return testing::finish(&t)
}
PLEB
"$COMPILER" build -O2 "$TMP/mac_task.pleb" -o "$TMP/mac_task"
"$TMP/mac_task"
echo "  [ok] std/task"

echo "=== [5/7] Deterministic VM (run --vm, build --vm, --seed, --fuel, float parity) ==="
cat > "$TMP/mac_vm.pleb" <<'PLEB'
import std/io
import std/math

func main() err {
    x := math::sqrt(2.0) + math::sin(0.5)
    return io::print(x.to_str())
}
PLEB
"$COMPILER" build -O2 "$TMP/mac_vm.pleb" -o "$TMP/mac_vm_nat"
"$COMPILER" build --vm --seed 42 "$TMP/mac_vm.pleb" -o "$TMP/mac_vm_bin"
"$TMP/mac_vm_nat" > "$TMP/vm_nat.out"
"$COMPILER" run --vm --seed 42 "$TMP/mac_vm.pleb" > "$TMP/vm_run.out"
"$TMP/mac_vm_bin" > "$TMP/vm_bin.out"
cmp "$TMP/vm_nat.out" "$TMP/vm_run.out"
cmp "$TMP/vm_nat.out" "$TMP/vm_bin.out"

cat > "$TMP/mac_fuel.pleb" <<'PLEB'
func main() err {
    x := 0
    for i := 0; i < 10000; i = i + 1 { x = x + i }
    return noerr
}
PLEB
FUEL_RC=0
"$COMPILER" run --vm --fuel 500 "$TMP/mac_fuel.pleb" > /dev/null 2> "$TMP/fuel.err" || FUEL_RC=$?
test "$FUEL_RC" -eq 1
grep -q 'fuel exhausted' "$TMP/fuel.err"
echo "  [ok] deterministic VM"

echo "=== [6/7] pleb test (laws + test_* + --format json) ==="
cat > "$TMP/sample_test.pleb" <<'PLEB'
func clamp_pos(x: int) int {
    if x < 0 { return 0 }
    return x
}

law clamp_pos_nonneg(x: int) {
    clamp_pos(x) >= 0
}

func test_clamp_pos() err {
    if clamp_pos(-4) != 0 { return error("expected 0") }
    if clamp_pos(9) != 9 { return error("expected 9") }
    return noerr
}
PLEB
TEST_OUT=$("$COMPILER" test "$TMP/sample_test.pleb")
grep -Eq 'PROVED[[:space:]]+clamp_pos_nonneg' <<< "$TEST_OUT"
grep -Eq 'PASS[[:space:]]+test_clamp_pos' <<< "$TEST_OUT"
TEST_JSON=$("$COMPILER" test --format json "$TMP/sample_test.pleb")
python3 -c 'import json, sys; d = json.loads(sys.argv[1]); assert d.get("ok") is True, d' "$TEST_JSON"
echo "  [ok] pleb test & --format json"

echo "=== [7/7] macOS shared-cache -O2 parity (std/crypto/ed25519) ==="
export PLEB_CACHE_DIR="$TMP/shared-cache"
cat > "$TMP/ed1.pleb" <<'PLEB'
import std/crypto/ed25519
import std/encoding/hex
import std/io

func main() err {
    seed, e0 := hex::decode("9d61b19deffd5a60ba844af492ec2cc44449c5697b326919703bac031cae7f60")
    if e0 != noerr { return e0 }
    pub, e1 := ed25519::public_key(&seed)
    if e1 != noerr { return e1 }
    return io::print(hex::encode(&pub).slice(0, 12))
}
PLEB
cat > "$TMP/ed2.pleb" <<'PLEB'
import std/crypto/aes
import std/crypto/chacha20
import std/crypto/ed25519
import std/crypto/hmac
import std/io

func main() err {
    k: list<byte>
    for i := 0; i < 32; i = i + 1 { k.push(0x33) }
    pub, e1 := ed25519::x25519_public(&k)
    if e1 != noerr { return e1 }
    mac := hmac::sum_sha256(&k, &pub)
    return io::print(mac.len().to_str())
}
PLEB
"$COMPILER" build -O2 "$TMP/ed1.pleb" -o "$TMP/ed1_cached"
"$COMPILER" build -O2 "$TMP/ed2.pleb" -o "$TMP/ed2_cached"
"$COMPILER" build -O2 "$TMP/ed1.pleb" -o "$TMP/ed1_cached"
"$COMPILER" build -O2 --no-cache "$TMP/ed1.pleb" -o "$TMP/ed1_cold"
"$COMPILER" build -O2 --no-cache "$TMP/ed2.pleb" -o "$TMP/ed2_cold"
cmp "$TMP/ed1_cached" "$TMP/ed1_cold"
cmp "$TMP/ed2_cached" "$TMP/ed2_cold"
test "$("$TMP/ed1_cached")" = "d75a980182b1"
test "$("$TMP/ed2_cached")" = "32"
echo "  [ok] macOS shared-cache (-O2 byte-identical to --no-cache)"

echo "MACOS-NATIVE GREEN"
