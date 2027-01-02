# Native Windows x86-64 verification suite for pleb.exe.
#
#   pwsh -NoProfile -File scripts/check-windows-native.ps1 -Compiler path\to\pleb.exe
#
# Also compatible with Windows PowerShell 5.1.
param(
    [Parameter(Mandatory = $true)]
    [string]$Compiler
)

$ErrorActionPreference = 'Stop'
$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$CompilerPath = (Resolve-Path $Compiler).Path
$TempDir = Join-Path ([System.IO.Path]::GetTempPath()) ("pleb-win-native-" + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $TempDir -Force | Out-Null

function Invoke-Checked {
    param(
        [string]$Exe,
        [string[]]$Arguments,
        [string]$Label
    )
    $out = & $Exe @Arguments 2>&1
    if ($LASTEXITCODE -ne 0) {
        $text = ($out | Out-String)
        throw "$Label failed (exit $LASTEXITCODE):`n$text"
    }
    return ($out | Out-String)
}

try {
    Write-Host "=== [1/8] Compiler version & check --std ==="
    $ver = Invoke-Checked -Exe $CompilerPath -Arguments @('--version') -Label 'pleb --version'
    Write-Host ($ver.Trim())
    if ($ver -notmatch 'target: windows-x86_64') {
        throw "Expected target: windows-x86_64, got:`n$ver"
    }
    $null = Invoke-Checked -Exe $CompilerPath -Arguments @('check', '--std') -Label 'pleb check --std'
    Write-Host "  [ok] check --std"

    Write-Host "=== [2/8] std/os native Win32 checks ==="
    $osSrc = Join-Path $TempDir 'win_os.pleb'
    $osExe = Join-Path $TempDir 'win_os.exe'
    $osWork = Join-Path $TempDir 'os-work'
    New-Item -ItemType Directory -Path $osWork -Force | Out-Null
    @'
import std/io
import std/os
import std/path
import std/str
import std/testing

func main() err {
    t := testing::new("win_os")
    args, aerr := os::args()
    testing::assert_noerr(&mut t, "args", aerr)
    workdir := args[0].clone()

    p := os::getpid()
    testing::assert_true(&mut t, "pid > 0", p > 0)

    ev, ee := os::getenv("PLEB_WIN_TEST_VAL")
    testing::assert_noerr(&mut t, "getenv set", ee)
    ev_ok  := false
    got_ev := ""
    if ev.is_some {
        ev_ok = true
        got_ev = ev.value
    }
    testing::assert_true(&mut t, "getenv is_some", ev_ok)
    testing::assert_eq_str(&mut t, "getenv value", got_ev, "hello-win-λ")

    space_ev, eee := os::getenv("PLEB_WIN_SPACES")
    testing::assert_noerr(&mut t, "getenv spaces", eee)
    space_ok  := false
    got_space := "WRONG"
    if space_ev.is_some {
        space_ok = true
        got_space = space_ev.value
    }
    testing::assert_true(&mut t, "getenv spaces is_some", space_ok)
    testing::assert_eq_str(&mut t, "getenv spaces value", got_space, "a=b=c")

    miss_ev, mee := os::getenv("PLEB_WIN_MISSING_XYZ_999")
    testing::assert_noerr(&mut t, "getenv missing", mee)
    miss_ok := !miss_ev.is_some
    testing::assert_true(&mut t, "getenv missing is_none", miss_ok)
    testing::assert_eq_str(&mut t, "getenv_or fallback", os::getenv_or("PLEB_WIN_MISSING_XYZ_999", "fb"), "fb")

    env_all, eae := os::environ()
    testing::assert_noerr(&mut t, "environ", eae)
    saw_key := false
    for entry in env_all {
        if entry == "PLEB_WIN_TEST_VAL=hello-win-λ" { saw_key = true }
    }
    testing::assert_true(&mut t, "environ contains test var", saw_key)

    fpath := path::join(workdir.clone(), "data.bin")
    payload := "abc0123456789".bytes()
    we := os::write_bytes(fpath.clone(), payload.clone())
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
    testing::assert_eq_int(&mut t, "stat size appended", st2.size, 16)

    tf, tfe := os::temp_file("pleb-win")
    testing::assert_noerr(&mut t, "temp_file", tfe)
    tf_path := tf.path.clone()
    twe := os::write_all(&tf, "tmp".bytes())
    testing::assert_noerr(&mut t, "temp_file write", twe)
    tce := os::close(&mut tf)
    testing::assert_noerr(&mut t, "temp_file close", tce)
    tre := io::remove(tf_path)
    testing::assert_noerr(&mut t, "temp_file remove", tre)

    orig_cwd, cwe := os::getwd()
    testing::assert_noerr(&mut t, "getwd", cwe)
    che := os::chdir(workdir.clone())
    testing::assert_noerr(&mut t, "chdir", che)
    new_cwd, nce := os::getwd()
    testing::assert_noerr(&mut t, "getwd after chdir", nce)
    testing::assert_true(&mut t, "cwd moved", str::contains(str::to_lower(new_cwd), "os-work"))
    che2 := os::chdir(orig_cwd)
    testing::assert_noerr(&mut t, "chdir restore", che2)

    return testing::finish(&t)
}
'@ | Set-Content -Path $osSrc -Encoding UTF8
    # Rewrite without UTF-8 BOM for strict parsing.
    [System.IO.File]::WriteAllText($osSrc, (Get-Content -Path $osSrc -Raw), (New-Object System.Text.UTF8Encoding($false)))
    $null = Invoke-Checked -Exe $CompilerPath -Arguments @('build', '-O2', $osSrc, '-o', $osExe) -Label 'build win_os'
    $env:PLEB_WIN_TEST_VAL = 'hello-win-λ'
    $env:PLEB_WIN_SPACES = 'a=b=c'
    $osOut = Invoke-Checked -Exe $osExe -Arguments @($osWork) -Label 'run win_os'
    Write-Host ("  [ok] std/os: " + $osOut.Trim())

    Write-Host "=== [3/8] std/net (TCP/UDP/poll/nb/timeout) & std/net/http loopback ==="
    $netSrc = Join-Path $TempDir 'win_net.pleb'
    $netExe = Join-Path $TempDir 'win_net.exe'
    $netCode = @'
import std/bytes
import std/net
import std/net/http
import std/str
import std/sync
import std/testing

func close_both(conn: &mut net::TcpConn, ln: &mut net::TcpListener, cause: err) err {
    c1 := net::tcp_close(conn)
    c2 := net::close_listener(ln)
    if c1 != noerr {
        if c2 != noerr { return cause }
        return cause
    }
    if c2 != noerr { return cause }
    return cause
}

func tcp_echo_worker(ln: net::TcpListener) err {
    conn, aerr := net::accept(&ln)
    if aerr != noerr {
        c2 := net::close_listener(&mut ln)
        if c2 != noerr { return aerr }
        return aerr
    }
    data, rerr := net::tcp_read_exact(&conn, 8)
    if rerr != noerr { return close_both(&mut conn, &mut ln, rerr) }
    werr := net::tcp_write_all(&conn, &data)
    if werr != noerr { return close_both(&mut conn, &mut ln, werr) }
    serr := net::tcp_shutdown(&conn, net::shut_wr())
    if serr != noerr { return close_both(&mut conn, &mut ln, serr) }
    c1 := net::tcp_close(&mut conn)
    c2 := net::close_listener(&mut ln)
    if c1 != noerr {
        if c2 != noerr { return c1 }
        return c1
    }
    return c2
}

func http_server_worker(ln: net::TcpListener) err {
    for i := 0; i < 2; i = i + 1 {
        conn, aerr := net::accept(&ln)
        if aerr != noerr {
            c2 := net::close_listener(&mut ln)
            if c2 != noerr { return aerr }
            return aerr
        }
        leftover: list<byte>
        req, has_req, rerr := http::read_request(&conn, &mut leftover)
        if rerr != noerr { return close_both(&mut conn, &mut ln, rerr) }
        if has_req {
            resp := http::text_response(404, "not found")
            if req.path == "/ping" {
                resp = http::text_response(200, "pong-win")
            } else if req.path == "/echo" {
                s, se := bytes::to_str(req.body)
                if se == noerr { resp = http::json_response(200, "{\"echo\":\"" + s + "\"}") }
            }
            werr := http::write_response(&conn, &resp, false)
            if werr != noerr { return close_both(&mut conn, &mut ln, werr) }
        }
        ce := net::tcp_close(&mut conn)
        if ce != noerr {
            c2 := net::close_listener(&mut ln)
            if c2 != noerr { return ce }
            return ce
        }
    }
    return net::close_listener(&mut ln)
}

func main() err {
    t := testing::new("win_net")

    # TCP loopback + poll_fd + poll_many + shutdown
    ln, le := net::listen_tcp("127.0.0.1", 0)
    testing::assert_noerr(&mut t, "tcp listen", le)
    port := ln.port.clone()
    h := sync::spawn(tcp_echo_worker, ln)
    c, ce := net::dial_tcp_within("127.0.0.1", port, 3000)
    testing::assert_noerr(&mut t, "dial_tcp_within ok", ce)
    ping := "win-ping".bytes()
    twe := net::tcp_write_all(&c, &ping)
    testing::assert_noerr(&mut t, "tcp_write_all", twe)
    rev, pe := net::poll_fd(c.fd.clone(), net::poll_in(), 2000)
    testing::assert_noerr(&mut t, "poll_fd", pe)
    testing::assert_true(&mut t, "poll_fd readable", rev > 0)
    revs, pme := net::poll_many([c.fd.clone()], [net::poll_in()], 1000)
    testing::assert_noerr(&mut t, "poll_many", pme)
    testing::assert_eq_int(&mut t, "poll_many len", revs.len(), 1)
    testing::assert_true(&mut t, "poll_many readable", revs[0] > 0)
    echo, re := net::tcp_read_exact(&c, 8)
    testing::assert_noerr(&mut t, "tcp_read_exact", re)
    testing::assert_eq_bytes(&mut t, "tcp echo", &echo, &ping)
    tce := net::tcp_close(&mut c)
    testing::assert_noerr(&mut t, "tcp_close", tce)
    je := h.join()
    testing::assert_noerr(&mut t, "tcp worker join", je)

    # Non-blocking accept_nb returns would_block when no client is queued.
    nbl, nble := net::listen_tcp("127.0.0.1", 0)
    testing::assert_noerr(&mut t, "nb listen", nble)
    nb_port := nbl.port.clone()
    sbe := net::set_listener_nonblocking(&nbl, true)
    testing::assert_noerr(&mut t, "set_listener_nonblocking", sbe)
    ign_c, has_c, ac_err := net::accept_nb(&nbl)
    testing::assert_noerr(&mut t, "accept_nb empty ok", ac_err)
    testing::assert_true(&mut t, "accept_nb no conn", !has_c && ign_c.closed)
    nbcl := net::close_listener(&mut nbl)
    testing::assert_noerr(&mut t, "nb listener close", nbcl)

    # Connection refused on closed port fails promptly with dial_tcp_within.
    ref_c, ref_e := net::dial_tcp_within("127.0.0.1", nb_port, 1000)
    testing::assert_err(&mut t, "dial refused err", ref_e)
    testing::assert_true(&mut t, "dial refused closed", ref_c.closed)

    # UDP loopback
    u1, u1e := net::bind_udp("127.0.0.1", 0)
    u2, u2e := net::bind_udp("127.0.0.1", 0)
    testing::assert_noerr(&mut t, "udp bind 1", u1e)
    testing::assert_noerr(&mut t, "udp bind 2", u2e)
    ub := "win-udp".bytes()
    sent, use := net::udp_send_to(&u1, "127.0.0.1", u2.port.clone(), ub.clone())
    testing::assert_noerr(&mut t, "udp send", use)
    testing::assert_eq_int(&mut t, "udp sent len", sent, 7)
    got_u, uip, uport, ure := net::udp_recv_from(&u2, 128)
    testing::assert_noerr(&mut t, "udp recv", ure)
    testing::assert_eq_bytes(&mut t, "udp payload", &got_u, &ub)
    testing::assert_eq_str(&mut t, "udp peer ip", uip, "127.0.0.1")
    testing::assert_true(&mut t, "udp peer port > 0", uport > 0)
    uc1 := net::udp_close(&mut u1)
    uc2 := net::udp_close(&mut u2)
    testing::assert_noerr(&mut t, "udp close 1", uc1)
    testing::assert_noerr(&mut t, "udp close 2", uc2)

    # Unsupported Linux-only hooks return clean errors on Windows.
    ep, epe := net::poller_new()
    testing::assert_err(&mut t, "epoll unsupported", epe)
    testing::assert_true(&mut t, "epoll closed", ep.closed)
    ux, uxe := net::dial_unix("/tmp/none.sock")
    testing::assert_err(&mut t, "unix unsupported", uxe)
    testing::assert_true(&mut t, "unix closed", ux.closed)

    # HTTP/1.1 loopback GET + POST
    hl, hle := net::listen_tcp("127.0.0.1", 0)
    testing::assert_noerr(&mut t, "http listen", hle)
    base := "http://127.0.0.1:" + hl.port.to_str()
    hh := sync::spawn(http_server_worker, hl)
    rg, ge := http::get(base.clone() + "/ping")
    testing::assert_noerr(&mut t, "http get", ge)
    testing::assert_eq_int(&mut t, "http get status", rg.status, 200)
    gb, gbe := bytes::to_str(rg.body)
    testing::assert_noerr(&mut t, "http get utf8", gbe)
    testing::assert_eq_str(&mut t, "http get body", gb, "pong-win")
    rp, pe2 := http::post(base + "/echo", "text/plain", "winsock".bytes())
    testing::assert_noerr(&mut t, "http post", pe2)
    pb, pbe := bytes::to_str(rp.body)
    testing::assert_noerr(&mut t, "http post utf8", pbe)
    testing::assert_eq_str(&mut t, "http post body", pb, "{\"echo\":\"winsock\"}")
    hje := hh.join()
    testing::assert_noerr(&mut t, "http server join", hje)

    return testing::finish(&t)
}
'@
    [System.IO.File]::WriteAllText($netSrc, $netCode, (New-Object System.Text.UTF8Encoding($false)))
    $null = Invoke-Checked -Exe $CompilerPath -Arguments @('build', '-O2', $netSrc, '-o', $netExe) -Label 'build win_net'
    $netOut = Invoke-Checked -Exe $netExe -Arguments @() -Label 'run win_net'
    Write-Host ("  [ok] std/net + http: " + $netOut.Trim())

    Write-Host "=== [4/8] std/crypto/tls TLS 1.3 loopback ==="
    $stdlibPy = Get-Content -Path (Join-Path $RepoRoot 'scripts\check-stdlib.py') -Raw
    if ($stdlibPy -notmatch '(?s)TLS13_CERT = """\\\r?\n(.*?)\r?\n"""') {
        throw "Could not extract TLS13_CERT from scripts/check-stdlib.py"
    }
    $certPem = $Matches[1].Trim() + "`n"
    if ($stdlibPy -notmatch '(?s)TLS13_KEY = """\\\r?\n(.*?)\r?\n"""') {
        throw "Could not extract TLS13_KEY from scripts/check-stdlib.py"
    }
    $keyPem = $Matches[1].Trim() + "`n"
    $certFile = Join-Path $TempDir 'tls-cert.pem'
    $keyFile = Join-Path $TempDir 'tls-key.pem'
    [System.IO.File]::WriteAllText($certFile, $certPem, (New-Object System.Text.UTF8Encoding($false)))
    [System.IO.File]::WriteAllText($keyFile, $keyPem, (New-Object System.Text.UTF8Encoding($false)))

    $tlsSrc = Join-Path $TempDir 'win_tls.pleb'
    $tlsExe = Join-Path $TempDir 'win_tls.exe'
    $tlsCode = @'
import std/crypto/keys
import std/crypto/tls
import std/io
import std/net
import std/os

func main() err {
    argv, ae := os::args()
    if ae != noerr { return ae }
    cert_pem, ce := os::read_file(argv[0].clone())
    if ce != noerr { return ce }
    key_pem, ke := os::read_file(argv[1].clone())
    if ke != noerr { return ke }
    pair, le := keys::load(cert_pem, key_pem, ["localhost"])
    if le != noerr { return le }
    ln, ne := net::listen_tcp("127.0.0.1", 0)
    if ne != noerr { return ne }
    pe := io::print("PORT " + ln.port.to_str())
    if pe != noerr {
        c := net::close_listener(&mut ln)
        if c != noerr { return pe }
        return pe
    }
    raw_conn, ae2 := net::accept(&ln)
    if ae2 != noerr {
        c := net::close_listener(&mut ln)
        if c != noerr { return ae2 }
        return ae2
    }
    tc, te := tls::accept_tcp(raw_conn, [pair])
    if te != noerr {
        c := net::close_listener(&mut ln)
        if c != noerr { return te }
        return te
    }
    msg, re := tls::read(&mut tc, 1024)
    if re != noerr {
        c1 := tls::close(&mut tc)
        c2 := net::close_listener(&mut ln)
        if c1 != noerr {
            if c2 != noerr { return re }
            return re
        }
        if c2 != noerr { return re }
        return re
    }
    we := tls::write_all(&mut tc, &msg)
    c1 := tls::close(&mut tc)
    c2 := net::close_listener(&mut ln)
    if we != noerr {
        if c1 != noerr {
            if c2 != noerr { return we }
            return we
        }
        if c2 != noerr { return we }
        return we
    }
    if c1 != noerr {
        if c2 != noerr { return c1 }
        return c1
    }
    return c2
}
'@
    [System.IO.File]::WriteAllText($tlsSrc, $tlsCode, (New-Object System.Text.UTF8Encoding($false)))
    $null = Invoke-Checked -Exe $CompilerPath -Arguments @('build', '-O2', $tlsSrc, '-o', $tlsExe) -Label 'build win_tls'

    $opensslCmd = Get-Command openssl -ErrorAction SilentlyContinue
    $opensslPath = if ($opensslCmd) {
        $opensslCmd.Source
    } elseif (Test-Path 'C:\Program Files\Git\usr\bin\openssl.exe') {
        'C:\Program Files\Git\usr\bin\openssl.exe'
    } elseif (Test-Path 'C:\Program Files\Git\mingw64\bin\openssl.exe') {
        'C:\Program Files\Git\mingw64\bin\openssl.exe'
    } else {
        throw 'openssl executable not found (needed to negotiate TLS_CHACHA20_POLY1305_SHA256 with win_tls)'
    }

    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $tlsExe
    $psi.Arguments = "`"$certFile`" `"$keyFile`""
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.UseShellExecute = $false
    $srv = [System.Diagnostics.Process]::Start($psi)
    try {
        $portLine = $srv.StandardOutput.ReadLine()
        if (-not $portLine -or $portLine -notmatch '^PORT (\d+)$') {
            $errText = $srv.StandardError.ReadToEnd()
            throw "win_tls did not print PORT (got '$portLine', stderr='$errText')"
        }
        $tlsPort = [int]$Matches[1]
        $payload = "hello-windows-tls13-loopback!`n"

        $cpsi = New-Object System.Diagnostics.ProcessStartInfo
        $cpsi.FileName = $opensslPath
        $cpsi.Arguments = "s_client -connect 127.0.0.1:$tlsPort -servername localhost -tls1_3 -ciphersuites TLS_CHACHA20_POLY1305_SHA256 -CAfile `"$certFile`" -verify_return_error -quiet"
        $cpsi.RedirectStandardInput = $true
        $cpsi.RedirectStandardOutput = $true
        $cpsi.RedirectStandardError = $true
        $cpsi.UseShellExecute = $false
        $cli = [System.Diagnostics.Process]::Start($cpsi)
        try {
            $cli.StandardInput.Write($payload)
            $cli.StandardInput.Flush()
            $cli.StandardInput.Close()
            $gotText = $cli.StandardOutput.ReadToEnd()
            $cliErr = $cli.StandardError.ReadToEnd()
            if (-not $cli.WaitForExit(15000)) {
                $cli.Kill()
                throw "openssl s_client timed out (stderr='$cliErr')"
            }
            if ($cli.ExitCode -ne 0) {
                throw "openssl s_client failed (exit $($cli.ExitCode)): stdout='$gotText' stderr='$cliErr'"
            }
            if ($gotText.Trim() -ne 'hello-windows-tls13-loopback!') {
                throw "TLS 1.3 echo mismatch: got='$gotText' stderr='$cliErr'"
            }
            Write-Host "  [ok] TLS 1.3 loopback (TLS_CHACHA20_POLY1305_SHA256, verified CA)"
        } finally {
            if (-not $cli.HasExited) { $cli.Kill() }
            $cli.Dispose()
        }
        if (-not $srv.WaitForExit(10000)) {
            throw "win_tls server did not exit within 10s"
        }
        if ($srv.ExitCode -ne 0) {
            throw "win_tls exited $($srv.ExitCode): $($srv.StandardError.ReadToEnd())"
        }
    } finally {
        if (-not $srv.HasExited) { $srv.Kill() }
        $srv.Dispose()
    }

    Write-Host "=== [5/8] std/task cooperative M:N scheduler ==="
    $taskSrc = Join-Path $TempDir 'win_task.pleb'
    $taskExe = Join-Path $TempDir 'win_task.exe'
    $taskCode = @'
import std/sync
import std/task
import std/testing
import std/time

func add_worker(a: int, b: int) int {
    task::yield_now()
    return a + b
}

func chan_worker(ch: channel<int>, v: int) err {
    e := time::sleep(time::ms(5))
    if e != noerr { return e }
    return ch.send(v)
}

func main() err {
    t := testing::new("win_task")
    h1 := task::spawn(add_worker, 19, 23)
    v1, e1 := h1.join()
    testing::assert_noerr(&mut t, "task join", e1)
    testing::assert_eq_int(&mut t, "task result", v1, 42)
    testing::assert_true(&mut t, "task workers > 0", task::workers() > 0)

    ch := sync::channel<int>(8)
    handles: list<handle<err>>
    for i := 0; i < 8; i = i + 1 {
        handles.push(task::spawn(chan_worker, ch.clone(), i.clone() + 1))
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
            he := hopt.value.join()
            testing::assert_noerr(&mut t, "task chan join", he)
        }
    }
    testing::assert_eq_int(&mut t, "task chan sum", sum, 36)
    return testing::finish(&t)
}
'@
    [System.IO.File]::WriteAllText($taskSrc, $taskCode, (New-Object System.Text.UTF8Encoding($false)))
    $null = Invoke-Checked -Exe $CompilerPath -Arguments @('build', '-O2', $taskSrc, '-o', $taskExe) -Label 'build win_task'
    $taskOut = Invoke-Checked -Exe $taskExe -Arguments @() -Label 'run win_task'
    Write-Host ("  [ok] std/task: " + $taskOut.Trim())

    Write-Host "=== [6/8] pleb test (laws + test_* + --format json) ==="
    $testFile = Join-Path $TempDir 'sample_test.pleb'
    $testCode = @'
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
'@
    [System.IO.File]::WriteAllText($testFile, $testCode, (New-Object System.Text.UTF8Encoding($false)))
    $testOut = Invoke-Checked -Exe $CompilerPath -Arguments @('test', $testFile) -Label 'pleb test'
    if ($testOut -notmatch 'PROVED\s+clamp_pos_nonneg' -or $testOut -notmatch 'PASS\s+test_clamp_pos') {
        throw "Unexpected pleb test output:`n$testOut"
    }
    $testJson = Invoke-Checked -Exe $CompilerPath -Arguments @('test', '--format', 'json', $testFile) -Label 'pleb test --format json'
    $parsed = $testJson | ConvertFrom-Json
    if (-not $parsed.ok) {
        throw "pleb test --format json returned ok=false:`n$testJson"
    }
    Write-Host "  [ok] pleb test & --format json"

    Write-Host "=== [7/8] Windows shared-cache -O2 parity (std/crypto/ed25519) ==="
    $cacheDir = Join-Path $TempDir 'shared-cache'
    $env:PLEB_CACHE_DIR = $cacheDir
    $p1 = Join-Path $TempDir 'ed1.pleb'
    $p2 = Join-Path $TempDir 'ed2.pleb'
    [System.IO.File]::WriteAllText($p1, @'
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
'@, (New-Object System.Text.UTF8Encoding($false)))
    [System.IO.File]::WriteAllText($p2, @'
import std/bytes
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
'@, (New-Object System.Text.UTF8Encoding($false)))
    $b1c = Join-Path $TempDir 'ed1_cached.exe'
    $b2c = Join-Path $TempDir 'ed2_cached.exe'
    $b1n = Join-Path $TempDir 'ed1_cold.exe'
    $b2n = Join-Path $TempDir 'ed2_cold.exe'
    $null = Invoke-Checked -Exe $CompilerPath -Arguments @('build', '-O2', $p1, '-o', $b1c) -Label 'build ed1 cached'
    $null = Invoke-Checked -Exe $CompilerPath -Arguments @('build', '-O2', $p2, '-o', $b2c) -Label 'build ed2 cached'
    $null = Invoke-Checked -Exe $CompilerPath -Arguments @('build', '-O2', $p1, '-o', $b1c) -Label 'rebuild ed1 cached'
    $null = Invoke-Checked -Exe $CompilerPath -Arguments @('build', '-O2', '--no-cache', $p1, '-o', $b1n) -Label 'build ed1 cold'
    $null = Invoke-Checked -Exe $CompilerPath -Arguments @('build', '-O2', '--no-cache', $p2, '-o', $b2n) -Label 'build ed2 cold'
    $h1c = (Get-FileHash -Path $b1c -Algorithm SHA256).Hash
    $h1n = (Get-FileHash -Path $b1n -Algorithm SHA256).Hash
    $h2c = (Get-FileHash -Path $b2c -Algorithm SHA256).Hash
    $h2n = (Get-FileHash -Path $b2n -Algorithm SHA256).Hash
    if ($h1c -ne $h1n -or $h2c -ne $h2n) {
        throw "Windows shared-cache byte mismatch: ed1=($h1c vs $h1n) ed2=($h2c vs $h2n)"
    }
    $o1 = (Invoke-Checked -Exe $b1c -Arguments @() -Label 'run ed1').Trim()
    $o2 = (Invoke-Checked -Exe $b2c -Arguments @() -Label 'run ed2').Trim()
    if ($o1 -ne 'd75a980182b1' -or $o2 -ne '32') {
        throw "Unexpected ed25519 outputs: o1=$o1 o2=$o2"
    }
    Write-Host "  [ok] Windows shared-cache (-O2 byte-identical to --no-cache)"

    Write-Host "=== [8/8] std/window Win32 windows ==="
    $winSrc = Join-Path $TempDir 'win_window.pleb'
    $winExe = Join-Path $TempDir 'win_window.exe'
    $winCode = @'
import std/image
import std/testing
import std/window

func has_quit(events: list<window::Event>) bool {
    for event in events {
        quit := match event {
            quit => true,
            key_down(k) => false,
            key_up(k) => false,
            mouse_move(x, y) => false,
            mouse_down(b, x, y) => false,
            mouse_up(b, x, y) => false,
        }
        if quit { return true }
    }
    return false
}

func main() err {
    t := testing::new("win_window")
    frame, fe := image::new_rgba(320, 200)
    testing::assert_noerr(&mut t, "frame", fe)
    first, e1 := window::open("pleb window test", 320, 200, false)
    testing::assert_noerr(&mut t, "open", e1)
    second, e2 := window::open("pleb second window", 320, 200, false)
    testing::assert_noerr(&mut t, "open second", e2)
    for i := 0; i < 5; i = i + 1 {
        pe := window::present(&mut first, &frame)
        testing::assert_noerr(&mut t, "present", pe)
        events, ve := window::poll_events(&mut first)
        testing::assert_noerr(&mut t, "poll", ve)
        testing::assert_true(&mut t, "no quit while open", !has_quit(events))
    }
    testing::assert_eq_int(&mut t, "frame_count", first.frame_count.clone(), 5)
    c1 := window::close(&mut first)
    testing::assert_noerr(&mut t, "close", c1)
    late := window::present(&mut first, &frame)
    testing::assert_true(&mut t, "present after close", late != noerr)
    pe2 := window::present(&mut second, &frame)
    testing::assert_noerr(&mut t, "second window still presents", pe2)
    c2 := window::close(&mut second)
    testing::assert_noerr(&mut t, "close second", c2)
    return testing::finish(&t)
}
'@
    [System.IO.File]::WriteAllText($winSrc, $winCode, (New-Object System.Text.UTF8Encoding($false)))
    $null = Invoke-Checked -Exe $CompilerPath -Arguments @('build', '-O2', $winSrc, '-o', $winExe) -Label 'build win_window'
    $winOut = Invoke-Checked -Exe $winExe -Arguments @() -Label 'run win_window'
    Write-Host ("  [ok] std/window: " + $winOut.Trim())

    Write-Host "WINDOWS-NATIVE GREEN"
} finally {
    if (Test-Path -Path $TempDir) {
        Remove-Item -Path $TempDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}
