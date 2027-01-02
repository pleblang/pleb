#!/usr/bin/env python3
"""End-to-end verification suite for Pleb's Go-style package manager (Track 10).

    python3 scripts/check-pkg-manager.py COMPILER

Verifies on linux-x86_64 and windows-x86_64:
  1. Compiles and launches the pure-Pleb reference `tools/pleb-proxy/main.pleb`
     HTTP proxy server over loopback.
  2. Diamond dependency graph served via proxy (`/@v/list`, `.info`, `.mod`, `.zip`):
       app -> example.com/acme/alpha@v1.0.0 -> example.com/acme/core@v1.0.0
       app -> example.com/acme/beta@v1.0.0  -> example.com/acme/core@v1.2.0
       (where alpha contains a verified `law` checked by `laws:<sha256>`)
  3. `pleb init example.com/acme/app` creates pleb.toml v2.
  4. `pleb get` fetches via pure-Pleb HTTP, extracts DEFLATE zip into cache,
     applies deterministic MVS (upgrading core v1.0.0 -> v1.2.0), and writes
     `pleb.sum` with `h1:` tree hashes, `/pleb.toml h1:`, and `laws:` digests.
  5. `pleb build` & execution confirms runtime sees MVS-selected `core@v1.2.0`.
  6. `pleb mod graph` and `pleb mod why example.com/acme/core` report exact edges/chain.
  7. `pleb mod verify` passes on intact cache, FAILS LOUD when a cached file is
     tampered with, and passes again after restoration.
  8. `pleb mod vendor` copies exact MVS build list into `vendor/`; shutting down
     the proxy, setting `PLEB_PROXY=off`, and deleting the global cache still
     builds cleanly 100% offline!
  9. `[replace]` local path override takes effect cleanly.
 10. Direct `git` fetching (`PLEB_PROXY` unset -> `direct`, `@latest` semver tags,
     `https://` normalization, GitHub 3-segment monorepo subdir + subdir tag, and
     comma-separated `PLEB_PROXY=<http_proxy>,direct` fallback).
 11. HTTPS proxy (`PLEB_PROXY=https://127.0.0.1:<port>`) via `curl` with
     `CURL_CA_BUNDLE`.
"""
import argparse
import functools
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import io
import os
from pathlib import Path
import shutil
import ssl
import subprocess
import tempfile
import threading
import time
import zipfile

ROOT = Path(__file__).resolve().parent.parent
EXE_SUFFIX = ".exe" if os.name == "nt" else ""


def make_env(
    tmp: Path,
    cache_dir: Path,
    proxy_val: str | None = None,
    extra: dict[str, str] | None = None,
) -> dict[str, str]:
    env: dict[str, str] = {
        "PATH": os.environ.get("PATH", "/usr/local/bin:/usr/bin:/bin"),
        "HOME": str(tmp),
        "PLEB_PKG_CACHE": str(cache_dir),
    }
    if os.name == "nt":
        for key in (
            "SYSTEMROOT",
            "WINDIR",
            "SYSTEMDRIVE",
            "COMSPEC",
            "TEMP",
            "TMP",
            "PATHEXT",
            "USERPROFILE",
        ):
            val = os.environ.get(key)
            if val is not None:
                env[key] = val
    if proxy_val is not None:
        env["PLEB_PROXY"] = proxy_val
    if extra:
        env.update(extra)
    return env


def find_openssl() -> str:
    found = shutil.which("openssl")
    if found:
        return found
    for candidate in (
        r"C:\Program Files\Git\usr\bin\openssl.exe",
        r"C:\Program Files\Git\mingw64\bin\openssl.exe",
    ):
        if Path(candidate).is_file():
            return candidate
    raise RuntimeError("openssl executable not found (needed for HTTPS proxy test)")


def git_run(args: list[str], cwd: Path) -> None:
    res = subprocess.run(
        ["git", *args],
        cwd=str(cwd),
        capture_output=True,
        text=True,
        timeout=60,
    )
    if res.returncode != 0:
        raise RuntimeError(f"git {' '.join(args)} failed:\nSTDOUT:\n{res.stdout}\nSTDERR:\n{res.stderr}")


def init_bare_git_repo(work: Path, bare: Path, commits: list[tuple[dict[str, str], str, str]]) -> None:
    work.mkdir(parents=True, exist_ok=True)
    bare.parent.mkdir(parents=True, exist_ok=True)
    git_run(["init", "-b", "main"], cwd=work)
    git_run(["config", "user.name", "Pleb Test"], cwd=work)
    git_run(["config", "user.email", "test@pleblang.org"], cwd=work)
    for files, message, tag in commits:
        for rel, content in files.items():
            dest = work / rel
            dest.parent.mkdir(parents=True, exist_ok=True)
            dest.write_text(content, encoding="utf-8", newline="\n")
        git_run(["add", "."], cwd=work)
        git_run(["commit", "-m", message], cwd=work)
        git_run(["tag", tag], cwd=work)
    git_run(["clone", "--bare", str(work), str(bare)], cwd=work.parent)


def zip_dir_bytes(src_dir: Path) -> bytes:
    buf = io.BytesIO()
    with zipfile.ZipFile(buf, "w", compression=zipfile.ZIP_DEFLATED) as zf:
        for p in sorted(src_dir.rglob("*")):
            if p.is_file() and ".git" not in p.parts:
                zf.write(p, p.relative_to(src_dir).as_posix())
    return buf.getvalue()


class HttpsProxyHandler(BaseHTTPRequestHandler):
    def __init__(self, *args, repo_root: Path, **kwargs):
        self.repo_root = repo_root
        super().__init__(*args, **kwargs)

    def log_message(self, format: str, *args) -> None:  # noqa: A002
        return

    def do_GET(self) -> None:  # noqa: N802
        path = self.path.split("?", 1)[0].lstrip("/")
        if "/@v/" not in path:
            self.send_response(404)
            self.end_headers()
            return
        mod_path, tail = path.split("/@v/", 1)
        if tail == "list":
            parent = self.repo_root.joinpath(*mod_path.split("/")[:-1])
            leaf = mod_path.split("/")[-1]
            versions: list[str] = []
            if parent.is_dir():
                prefix = leaf + "@"
                for child in sorted(parent.iterdir()):
                    if child.is_dir() and child.name.startswith(prefix):
                        versions.append(child.name[len(prefix) :])
            if not versions:
                self.send_response(404)
                self.end_headers()
                return
            payload = ("\n".join(versions) + "\n").encode("utf-8")
            self.send_response(200)
            self.send_header("Content-Type", "text/plain; charset=utf-8")
            self.send_header("Content-Length", str(len(payload)))
            self.end_headers()
            self.wfile.write(payload)
            return
        if tail.endswith(".zip"):
            ver = tail[:-4]
            mod_dir = self.repo_root.joinpath(*mod_path.split("/")[:-1], f"{mod_path.split('/')[-1]}@{ver}")
            if not mod_dir.is_dir():
                self.send_response(404)
                self.end_headers()
                return
            payload = zip_dir_bytes(mod_dir)
            self.send_response(200)
            self.send_header("Content-Type", "application/zip")
            self.send_header("Content-Length", str(len(payload)))
            self.end_headers()
            self.wfile.write(payload)
            return
        self.send_response(404)
        self.end_headers()


def run_pleb(pleb: Path, args: list[str], cwd: Path, env: dict[str, str], check: bool = True) -> subprocess.CompletedProcess:
    res = subprocess.run(
        [str(pleb), *args],
        cwd=str(cwd),
        env=env,
        capture_output=True,
        text=True,
        timeout=120,
    )
    if check and res.returncode != 0:
        raise RuntimeError(
            f"pleb {' '.join(args)} failed (rc={res.returncode}):\nSTDOUT:\n{res.stdout}\nSTDERR:\n{res.stderr}"
        )
    return res


def populate_repo(repo: Path) -> None:
    # example.com/acme/core@v1.0.0
    c10 = repo / "example.com" / "acme" / "core@v1.0.0"
    c10.mkdir(parents=True)
    (c10 / "pleb.toml").write_text(
        '[package]\nmodule = "example.com/acme/core"\npleb = "1.0"\n\n[deps]\n',
        encoding="utf-8",
    )
    (c10 / "lib.pleb").write_text(
        'func version_tag() str { return "core-v1.0.0" }\n'
        'func bump(x: int) int { return x + 1 }\n',
        encoding="utf-8",
    )

    # example.com/acme/core@v1.2.0 (MVS upgrade target!)
    c12 = repo / "example.com" / "acme" / "core@v1.2.0"
    c12.mkdir(parents=True)
    (c12 / "pleb.toml").write_text(
        '[package]\nmodule = "example.com/acme/core"\npleb = "1.0"\n\n[deps]\n',
        encoding="utf-8",
    )
    (c12 / "lib.pleb").write_text(
        'func version_tag() str { return "core-v1.2.0" }\n'
        'func bump(x: int) int { return x + 10 }\n',
        encoding="utf-8",
    )

    # example.com/acme/alpha@v1.0.0 (depends on core@v1.0.0 + has verified law!)
    a10 = repo / "example.com" / "acme" / "alpha@v1.0.0"
    a10.mkdir(parents=True)
    (a10 / "pleb.toml").write_text(
        '[package]\nmodule = "example.com/acme/alpha"\npleb = "1.0"\n\n[deps]\n'
        '"example.com/acme/core" = "v1.0.0"\n',
        encoding="utf-8",
    )
    (a10 / "lib.pleb").write_text(
        'import core\n\n'
        'func double_val(x: int) int { return x + x }\n\n'
        'func describe(x: int) str {\n'
        '    return "alpha(" + core::version_tag() + "," + core::bump(x).to_str() + ")"\n'
        '}\n\n'
        'law double_val_zero {\n'
        '    double_val(0) == 0 && double_val(5) == 10\n'
        '}\n'
        'proof {\n'
        '    done\n'
        '}\n',
        encoding="utf-8",
    )

    # example.com/acme/beta@v1.0.0 (depends on core@v1.2.0)
    b10 = repo / "example.com" / "acme" / "beta@v1.0.0"
    b10.mkdir(parents=True)
    (b10 / "pleb.toml").write_text(
        '[package]\nmodule = "example.com/acme/beta"\npleb = "1.0"\n\n[deps]\n'
        '"example.com/acme/core" = "v1.2.0"\n',
        encoding="utf-8",
    )
    (b10 / "lib.pleb").write_text(
        'import core\n\n'
        'func tag() str { return "beta(" + core::version_tag() + ")" }\n',
        encoding="utf-8",
    )

    # example.com/acme/unused@v0.1.0 (for testing `pleb mod tidy` pruning)
    u01 = repo / "example.com" / "acme" / "unused@v0.1.0"
    u01.mkdir(parents=True)
    (u01 / "pleb.toml").write_text(
        '[package]\nmodule = "example.com/acme/unused"\npleb = "1.0"\n\n[deps]\n',
        encoding="utf-8",
    )
    (u01 / "lib.pleb").write_text(
        'func noop() int { return 0 }\n',
        encoding="utf-8",
    )


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("compiler", type=Path)
    ns = parser.parse_args()
    pleb = ns.compiler.resolve()

    with tempfile.TemporaryDirectory(prefix="pleb-pkg-test-") as td:
        tmp = Path(td)
        repo = tmp / "repo"
        cache_dir = tmp / "pkg-cache"
        app = tmp / "app"
        app.mkdir()
        populate_repo(repo)

        # 1. Build and launch pure-Pleb reference proxy server
        proxy_bin = tmp / f"pleb-proxy{EXE_SUFFIX}"
        run_pleb(
            pleb,
            ["build", "-O1", "--no-cache", "-o", str(proxy_bin), str(ROOT / "tools" / "pleb-proxy" / "main.pleb")],
            cwd=ROOT,
            env=dict(os.environ),
        )
        port_file = tmp / "proxy.port"
        proxy_proc = subprocess.Popen(
            [str(proxy_bin), "--root", str(repo), "--port", "0", "--port-file", str(port_file)],
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
        )
        try:
            deadline = time.monotonic() + 10.0
            while not port_file.exists() and time.monotonic() < deadline:
                time.sleep(0.05)
            assert port_file.exists(), f"pleb-proxy failed to start: {proxy_proc.stderr.read() if proxy_proc.poll() is not None else 'timeout'}"
            port = int(port_file.read_text(encoding="utf-8").strip())
            proxy_url = f"http://127.0.0.1:{port}"

            env = make_env(tmp, cache_dir, proxy_url)

            # 2. `pleb init example.com/acme/app`
            r_init = run_pleb(pleb, ["init", "example.com/acme/app"], cwd=app, env=env)
            assert "example.com/acme/app" in r_init.stdout
            toml_text = (app / "pleb.toml").read_text(encoding="utf-8")
            assert 'module = "example.com/acme/app"' in toml_text
            print("  [ok] pleb init <module-path> (pleb.toml v2)")

            # 3. `pleb get` diamond dependencies via pure-Pleb HTTP proxy + MVS
            r_g1 = run_pleb(pleb, ["get", "example.com/acme/alpha@v1.0.0"], cwd=app, env=env)
            assert "v1.0.0" in r_g1.stdout
            r_g2 = run_pleb(pleb, ["get", "example.com/acme/beta@latest"], cwd=app, env=env)
            assert "v1.0.0" in r_g2.stdout
            r_g3 = run_pleb(pleb, ["get", "example.com/acme/unused@v0.1.0"], cwd=app, env=env)
            assert "v0.1.0" in r_g3.stdout

            toml_text = (app / "pleb.toml").read_text(encoding="utf-8")
            assert '"example.com/acme/core" = "v1.2.0"' in toml_text, f"MVS failed to upgrade core:\n{toml_text}"
            sum_text = (app / "pleb.sum").read_text(encoding="utf-8")
            assert "example.com/acme/alpha v1.0.0 h1:" in sum_text
            assert "example.com/acme/alpha v1.0.0 laws:" in sum_text
            assert "example.com/acme/alpha v1.0.0 laws:none" not in sum_text, f"expected non-empty law digest:\n{sum_text}"
            assert "example.com/acme/core v1.2.0 h1:" in sum_text
            print("  [ok] pleb get + pure-Pleb HTTP proxy + MVS upgrade (core v1.0.0 -> v1.2.0) + h1/laws pleb.sum")

            # 4. Write main.pleb importing alpha + beta and build/run
            (app / "main.pleb").write_text(
                'import std/io\nimport alpha\nimport beta\n\n'
                'func main() err {\n'
                '    return io::print(alpha::describe(5) + " " + beta::tag())\n'
                '}\n',
                encoding="utf-8",
            )
            app_bin = app / f"demo{EXE_SUFFIX}"
            run_pleb(pleb, ["build", "--no-cache", "-o", str(app_bin), "main.pleb"], cwd=app, env=env)
            out = subprocess.run([str(app_bin)], capture_output=True, text=True, check=True).stdout.strip()
            assert out == "alpha(core-v1.2.0,15) beta(core-v1.2.0)", f"unexpected MVS runtime output: {out!r}"
            print(f"  [ok] MVS-resolved build & execution: {out}")

            # 5. `pleb mod graph` & `pleb mod why`
            r_graph = run_pleb(pleb, ["mod", "graph"], cwd=app, env=env)
            assert "example.com/acme/alpha@v1.0.0 example.com/acme/core@v1.0.0" in r_graph.stdout
            assert "example.com/acme/beta@v1.0.0 example.com/acme/core@v1.2.0" in r_graph.stdout
            r_why = run_pleb(pleb, ["mod", "why", "example.com/acme/core"], cwd=app, env=env)
            assert "example.com/acme/app" in r_why.stdout and "example.com/acme/core" in r_why.stdout
            print("  [ok] pleb mod graph & pleb mod why")

            # 6. `pleb mod verify` pass + tamper detection
            r_ver = run_pleb(pleb, ["mod", "verify"], cwd=app, env=env)
            assert "all modules verified" in r_ver.stdout
            cached_core = cache_dir / "example.com" / "acme" / "core@v1.2.0" / "lib.pleb"
            orig_bytes = cached_core.read_bytes()
            cached_core.write_bytes(orig_bytes + b"# tampered\n")
            r_bad = run_pleb(pleb, ["mod", "verify"], cwd=app, env=env, check=False)
            assert r_bad.returncode != 0 and "mismatch" in (r_bad.stderr + r_bad.stdout), (
                f"tamper not detected: rc={r_bad.returncode} out={r_bad.stdout} err={r_bad.stderr}"
            )
            cached_core.write_bytes(orig_bytes)
            run_pleb(pleb, ["mod", "verify"], cwd=app, env=env)
            print("  [ok] pleb mod verify (h1 + laws pass & tamper rejection)")

            # 7. `pleb mod tidy` prunes `example.com/acme/unused`
            run_pleb(pleb, ["mod", "tidy"], cwd=app, env=env)
            toml_tidy = (app / "pleb.toml").read_text(encoding="utf-8")
            sum_tidy = (app / "pleb.sum").read_text(encoding="utf-8")
            assert "example.com/acme/unused" not in toml_tidy
            assert "example.com/acme/unused" not in sum_tidy
            assert '"example.com/acme/core" = "v1.2.0"' in toml_tidy
            print("  [ok] pleb mod tidy (pruned unused dep, preserved MVS graph)")

            # 8. `pleb mod vendor` -> kill proxy + nuke cache -> offline build!
            run_pleb(pleb, ["mod", "vendor"], cwd=app, env=env)
            assert (app / "vendor" / "modules.txt").exists()
            assert (app / "vendor" / "example.com" / "acme" / "core" / "lib.pleb").exists()

            # 10a. Comma-separated fallback: HTTP proxy misses `gitlib`, falls back to `direct`
            git_origin = tmp / "git-origin"
            init_bare_git_repo(
                tmp / "work-gitlib",
                git_origin / "example.com" / "acme" / "gitlib.git",
                [
                    (
                        {
                            "pleb.toml": '[package]\nmodule = "example.com/acme/gitlib"\npleb = "1.0"\n\n[deps]\n',
                            "lib.pleb": 'func label() str { return "gitlib-v0.1.0" }\n',
                        },
                        "v0.1.0",
                        "v0.1.0",
                    ),
                    (
                        {
                            "pleb.toml": '[package]\nmodule = "example.com/acme/gitlib"\npleb = "1.0"\n\n[deps]\n',
                            "lib.pleb": (
                                'func add_one(x: int) int { return x + 1 }\n'
                                'func label() str { return "gitlib-v0.2.0" }\n\n'
                                'law add_one_zero {\n'
                                '    add_one(0) == 1 && add_one(4) == 5\n'
                                '}\n'
                                'proof {\n'
                                '    done\n'
                                '}\n'
                            ),
                        },
                        "v0.2.0",
                        "v0.2.0",
                    ),
                ],
            )
            init_bare_git_repo(
                tmp / "work-mono",
                git_origin / "github.com" / "acme" / "mono.git",
                [
                    (
                        {
                            "README.md": "monorepo\n",
                            "subpkg/pleb.toml": '[package]\nmodule = "github.com/acme/mono/subpkg"\npleb = "1.0"\n\n[deps]\n',
                            "subpkg/lib.pleb": 'func greet() str { return "subpkg-v0.2.0" }\n',
                        },
                        "subpkg v0.2.0",
                        "subpkg/v0.2.0",
                    ),
                ],
            )
            # One module holding several libraries, none with a pleb.toml of its own.
            kit_files = {
                "pleb.toml": '[package]\nmodule = "github.com/acme/kit"\npleb = "1.0"\n\n[deps]\n',
                "lib.pleb": 'func label() str { return "kit" }\n',
                "retry/lib.pleb": "func twice(x: int) int { return x + x }\n",
                "cache/lib.pleb": (
                    "import kit/retry\n\n"
                    "func wait_for(x: int) int { return retry::twice(x) }\n"
                    "func same(x: int) int { return x }\n\n"
                    "law same_sample {\n"
                    "    same(3) == 3\n"
                    "}\n"
                    "proof {\n"
                    "    done\n"
                    "}\n"
                ),
            }
            init_bare_git_repo(
                tmp / "work-kit",
                git_origin / "github.com" / "acme" / "kit.git",
                [(kit_files, "kit v0.1.0", "v0.1.0")],
            )
            git_origin_uri = git_origin.resolve().as_uri().rstrip("/") + "/"
            git_cfg_extra = {
                "GIT_CONFIG_COUNT": "2",
                "GIT_CONFIG_KEY_0": f"url.{git_origin_uri}.insteadOf",
                "GIT_CONFIG_VALUE_0": "https://",
                "GIT_CONFIG_KEY_1": "protocol.file.allow",
                "GIT_CONFIG_VALUE_1": "always",
            }
            fb_cache = tmp / "fb-cache"
            fb_app = tmp / "fb-app"
            fb_app.mkdir()
            fb_env = make_env(tmp, fb_cache, f"{proxy_url},direct", git_cfg_extra)
            run_pleb(pleb, ["init", "example.com/acme/fbapp"], cwd=fb_app, env=fb_env)
            r_fb = run_pleb(pleb, ["get", "example.com/acme/gitlib"], cwd=fb_app, env=fb_env)
            assert "v0.2.0" in r_fb.stdout, f"expected proxy->direct fallback to v0.2.0, got: {r_fb.stdout}"
            print("  [ok] PLEB_PROXY=<http>,direct fallback fetches missing module via git")
        finally:
            proxy_proc.terminate()
            try:
                proxy_proc.wait(timeout=5)
            except subprocess.TimeoutExpired:
                proxy_proc.kill()

        shutil.rmtree(cache_dir)
        offline_env = make_env(tmp, cache_dir, "off")
        offline_bin = app / f"demo-offline{EXE_SUFFIX}"
        run_pleb(pleb, ["build", "--no-cache", "-o", str(offline_bin), "main.pleb"], cwd=app, env=offline_env)
        out_off = subprocess.run([str(offline_bin)], capture_output=True, text=True, check=True).stdout.strip()
        assert out_off == "alpha(core-v1.2.0,15) beta(core-v1.2.0)"
        print("  [ok] pleb mod vendor + 100% air-gapped offline build (proxy stopped, cache deleted)")

        # 9. `[replace]` local path override
        local_core = tmp / "local-core"
        local_core.mkdir()
        (local_core / "pleb.toml").write_text(
            '[package]\nmodule = "example.com/acme/core"\npleb = "1.0"\n\n[deps]\n',
            encoding="utf-8",
        )
        (local_core / "lib.pleb").write_text(
            'func version_tag() str { return "core-local-replace" }\n'
            'func bump(x: int) int { return x + 100 }\n',
            encoding="utf-8",
        )
        cur_toml = (app / "pleb.toml").read_text(encoding="utf-8")
        (app / "pleb.toml").write_text(
            cur_toml + '\n[replace]\n"example.com/acme/core" = { path = "../local-core" }\n',
            encoding="utf-8",
        )
        rep_bin = app / f"demo-replace{EXE_SUFFIX}"
        run_pleb(pleb, ["build", "--no-cache", "-o", str(rep_bin), "main.pleb"], cwd=app, env=offline_env)
        out_rep = subprocess.run([str(rep_bin)], capture_output=True, text=True, check=True).stdout.strip()
        assert out_rep == "alpha(core-local-replace,105) beta(core-local-replace)", f"replace failed: {out_rep!r}"
        print(f"  [ok] [replace] local path override: {out_rep}")

        # 10b. Direct git mode with PLEB_PROXY unset (default=direct)
        git_cache = tmp / "git-cache"
        git_app = tmp / "git-app"
        git_app.mkdir()
        git_env = make_env(tmp, git_cache, None, git_cfg_extra)
        run_pleb(pleb, ["init", "example.com/acme/gitapp"], cwd=git_app, env=git_env)
        r_gl = run_pleb(pleb, ["get", "example.com/acme/gitlib"], cwd=git_app, env=git_env)
        assert "v0.2.0" in r_gl.stdout, f"expected gitlib v0.2.0, got: {r_gl.stdout}"
        r_sub = run_pleb(
            pleb,
            ["get", "https://github.com/acme/mono/subpkg@v0.2.0"],
            cwd=git_app,
            env=git_env,
        )
        assert "v0.2.0" in r_sub.stdout, f"expected subpkg v0.2.0, got: {r_sub.stdout}"
        git_sum = (git_app / "pleb.sum").read_text(encoding="utf-8")
        assert "example.com/acme/gitlib v0.2.0 h1:" in git_sum
        assert "example.com/acme/gitlib v0.2.0 laws:" in git_sum
        assert "example.com/acme/gitlib v0.2.0 laws:none" not in git_sum, git_sum
        assert "github.com/acme/mono/subpkg v0.2.0 h1:" in git_sum
        assert not (git_cache / "example.com" / "acme" / "gitlib@v0.2.0" / ".git").exists()
        assert not (git_cache / "github.com" / "acme" / "mono" / "subpkg@v0.2.0" / ".git").exists()
        (git_app / "main.pleb").write_text(
            'import std/io\nimport gitlib\nimport subpkg\n\n'
            'func main() err {\n'
            '    return io::print(gitlib::label() + " " + subpkg::greet())\n'
            '}\n',
            encoding="utf-8",
        )
        git_bin = git_app / f"git-demo{EXE_SUFFIX}"
        run_pleb(pleb, ["build", "--no-cache", "-o", str(git_bin), "main.pleb"], cwd=git_app, env=git_env)
        git_out = subprocess.run([str(git_bin)], capture_output=True, text=True, check=True).stdout.strip()
        assert git_out == "gitlib-v0.2.0 subpkg-v0.2.0", f"unexpected git output: {git_out!r}"
        run_pleb(pleb, ["mod", "verify"], cwd=git_app, env=git_env)
        print(f"  [ok] direct git fetch (default PLEB_PROXY=direct, https:// URL, monorepo subdir, verify): {git_out}")

        # 10c. An exact version replaces the recorded one, also when it is older
        r_down = run_pleb(pleb, ["get", "example.com/acme/gitlib@v0.1.0"], cwd=git_app, env=git_env)
        assert "added example.com/acme/gitlib v0.1.0" in r_down.stdout, r_down.stdout
        assert '"example.com/acme/gitlib" = "v0.1.0"' in (git_app / "pleb.toml").read_text(encoding="utf-8")
        run_pleb(pleb, ["build", "--no-cache", "-o", str(git_bin), "main.pleb"], cwd=git_app, env=git_env)
        down_out = subprocess.run([str(git_bin)], capture_output=True, text=True, check=True).stdout.strip()
        assert down_out == "gitlib-v0.1.0 subpkg-v0.2.0", f"downgrade not used by build: {down_out!r}"
        r_up = run_pleb(pleb, ["get", "example.com/acme/gitlib"], cwd=git_app, env=git_env)
        assert "added example.com/acme/gitlib v0.2.0" in r_up.stdout, r_up.stdout
        print("  [ok] pleb get <module>@<older version> and back to latest")

        # 10d. An exact version that another module rules out is refused, and nothing is written
        pin_app = tmp / "pin-app"
        pin_app.mkdir()
        pin_env = make_env(tmp, tmp / "pin-cache", f"file://{repo.resolve().as_posix()}")
        for mod in ("alpha", "beta", "core"):
            for made in sorted((repo / "example.com" / "acme").glob(f"{mod}@*")):
                served = repo / "example.com" / "acme" / mod / "@v"
                served.mkdir(parents=True, exist_ok=True)
                (served / f"{made.name.split('@')[1]}.zip").write_bytes(zip_dir_bytes(made))
        run_pleb(pleb, ["init", "example.com/acme/pinapp"], cwd=pin_app, env=pin_env)
        run_pleb(pleb, ["get", "example.com/acme/beta@v1.0.0"], cwd=pin_app, env=pin_env)
        before = [(pin_app / name).read_bytes() for name in ("pleb.toml", "pleb.sum")]
        r_pin = run_pleb(pleb, ["get", "example.com/acme/core@v1.0.0"], cwd=pin_app, env=pin_env, check=False)
        assert r_pin.returncode != 0, f"expected a refusal, got: {r_pin.stdout}"
        assert "example.com/acme/beta@v1.0.0 requires v1.2.0" in r_pin.stderr + r_pin.stdout, r_pin.stderr
        assert before == [(pin_app / name).read_bytes() for name in ("pleb.toml", "pleb.sum")]
        print("  [ok] pleb get names the module that needs a newer version, and changes nothing")

        # 10e. A library that uses its siblings comes with the whole module; one that does not comes alone
        kit_app = tmp / "kit-app"
        kit_app.mkdir()
        run_pleb(pleb, ["init", "example.com/acme/kitapp"], cwd=kit_app, env=git_env)
        before = (kit_app / "pleb.toml").read_bytes()
        r_part = run_pleb(pleb, ["get", "github.com/acme/kit/cache"], cwd=kit_app, env=git_env, check=False)
        assert r_part.returncode != 0, r_part.stdout
        assert "uses other parts of github.com/acme/kit" in r_part.stderr + r_part.stdout, r_part.stderr
        assert before == (kit_app / "pleb.toml").read_bytes() and not (kit_app / "pleb.sum").exists()
        run_pleb(pleb, ["get", "github.com/acme/kit/retry"], cwd=kit_app, env=git_env)
        run_pleb(pleb, ["get", "github.com/acme/kit"], cwd=kit_app, env=git_env)
        kit_main = (
            "import std/io\nimport kit/cache\nimport retry\n\n"
            "func main() err { return io::print((cache::wait_for(4) + retry::twice(1)).to_str()) }\n"
        )
        (kit_app / "main.pleb").write_text(kit_main, encoding="utf-8")
        run_pleb(pleb, ["mod", "tidy"], cwd=kit_app, env=git_env)
        run_pleb(pleb, ["mod", "verify"], cwd=kit_app, env=git_env)
        kit_bin = kit_app / f"kit-demo{EXE_SUFFIX}"
        run_pleb(pleb, ["build", "--no-cache", "-o", str(kit_bin), "main.pleb"], cwd=kit_app, env=git_env)
        kit_out = subprocess.run([str(kit_bin)], capture_output=True, text=True, check=True).stdout.strip()
        assert kit_out == "10", f"unexpected kit output: {kit_out!r}"
        print("  [ok] a library that uses its siblings is refused alone, and works with the whole module")

        # 10f. With nothing downloaded, a build says what to run, and that is enough
        clean_env = make_env(tmp, tmp / "clean-cache", None, git_cfg_extra)
        r_clean = run_pleb(pleb, ["check", "main.pleb"], cwd=kit_app, env=clean_env, check=False)
        assert r_clean.returncode != 0
        assert "run `pleb mod verify` to download it" in r_clean.stderr + r_clean.stdout, r_clean.stderr
        run_pleb(pleb, ["mod", "verify"], cwd=kit_app, env=clean_env)
        run_pleb(pleb, ["check", "main.pleb"], cwd=kit_app, env=clean_env)
        (kit_app / "typo.pleb").write_text("import kit/nothing\n\nfunc main() err { return noerr }\n", encoding="utf-8")
        r_typo = run_pleb(pleb, ["check", "typo.pleb"], cwd=kit_app, env=clean_env, check=False)
        assert r_typo.returncode != 0 and "pleb mod verify" not in r_typo.stderr + r_typo.stdout, r_typo.stderr
        print("  [ok] a module that is not downloaded is reported with the command that fetches it")

        # 11. HTTPS proxy via curl + CURL_CA_BUNDLE
        openssl = find_openssl()
        cert_file = tmp / "proxy-cert.pem"
        key_file = tmp / "proxy-key.pem"
        ext_file = tmp / "proxy-ext.cnf"
        ext_file.write_text("subjectAltName=IP:127.0.0.1\n", encoding="utf-8")
        subprocess.run(
            [
                openssl,
                "req",
                "-x509",
                "-newkey",
                "rsa:2048",
                "-nodes",
                "-keyout",
                str(key_file),
                "-out",
                str(cert_file),
                "-days",
                "1",
                "-subj",
                "/CN=127.0.0.1",
                "-addext",
                "subjectAltName=IP:127.0.0.1",
            ],
            check=True,
            capture_output=True,
            text=True,
            timeout=60,
        )
        handler = functools.partial(HttpsProxyHandler, repo_root=repo)
        httpd = ThreadingHTTPServer(("127.0.0.1", 0), handler)
        ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        ctx.load_cert_chain(certfile=str(cert_file), keyfile=str(key_file))
        httpd.socket = ctx.wrap_socket(httpd.socket, server_side=True)
        https_port = httpd.server_address[1]
        thread = threading.Thread(target=httpd.serve_forever, daemon=True)
        thread.start()
        try:
            https_cache = tmp / "https-cache"
            https_app = tmp / "https-app"
            https_app.mkdir()
            https_env = make_env(
                tmp,
                https_cache,
                f"https://127.0.0.1:{https_port}",
                {"CURL_CA_BUNDLE": str(cert_file)},
            )
            run_pleb(pleb, ["init", "example.com/acme/httpsapp"], cwd=https_app, env=https_env)
            r_ht = run_pleb(pleb, ["get", "example.com/acme/core@latest"], cwd=https_app, env=https_env)
            assert "v1.2.0" in r_ht.stdout, f"expected https proxy v1.2.0, got: {r_ht.stdout}"
            (https_app / "main.pleb").write_text(
                'import std/io\nimport core\n\n'
                'func main() err {\n'
                '    return io::print(core::version_tag())\n'
                '}\n',
                encoding="utf-8",
            )
            https_bin = https_app / f"https-demo{EXE_SUFFIX}"
            run_pleb(pleb, ["build", "--no-cache", "-o", str(https_bin), "main.pleb"], cwd=https_app, env=https_env)
            https_out = subprocess.run([str(https_bin)], capture_output=True, text=True, check=True).stdout.strip()
            assert https_out == "core-v1.2.0", f"unexpected https proxy output: {https_out!r}"
            run_pleb(pleb, ["mod", "verify"], cwd=https_app, env=https_env)
            print(f"  [ok] HTTPS proxy via curl + CURL_CA_BUNDLE: {https_out}")
        finally:
            httpd.shutdown()
            httpd.server_close()
            thread.join(timeout=5)

    print(
        "Package manager verification OK: pleb.toml v2, pleb.sum (h1 + laws), MVS, "
        "pure-Pleb HTTP proxy, HTTPS proxy (curl), direct git fetch, proxy fallback, "
        "vendor, replace, tidy/verify/graph/why all passed"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
