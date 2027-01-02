#!/usr/bin/env python3
"""Single-source-of-truth documentation & LLM brief generator (Track 5).

    python3 docs-site/generate.py [--pleb /path/to/pleb] [--out docs-site/dist]

Generates:
  Human site (dual Vellum & Laurel light default + Laurel & Basalt dark theme):
    /index.html, /docs/index.html     - Language hub, Getting Started, Guide, Soundness & Benchmarks
    /docs/errors/index.html           - Interactive searchable error/warning matrix (E001-E306, W101-W105)
    /docs/quickstart/index.html       - Rendered QUICKSTART.md
    /docs/guide/index.html            - Rendered GUIDE.md
    /docs/spec/index.html             - Rendered SPEC.md + GRAMMAR.md + FMT.md
    /docs/benchmarks/index.html       - Rendered docs/BENCHMARKS.md
    /pkg/index.html                   - 3-column package portal with instant `/` fuzzy search
    /pkg/<slug>/index.html            - Per-module 3-column docs with Types/Constants/Functions/Laws & Verified Law Badges
  Machine / LLM endpoints (strict token budgets):
    /llms.txt                         - Root LLM index
    /llm/lang-brief.md                - <= 1,500 tokens complete language + pitfall brief
    /llm/std-index.md                 - <= 800 tokens 59-module index
    /llm/pkg/<slug>.md                - Per-module compact markdown API + laws
    /llm/errors.json                  - Machine-readable JSON error & warning catalog
    /llm/full-brief.md                - Single-file combined brief for large-context sessions
"""
import argparse
from datetime import datetime, timezone
from email.utils import format_datetime
import html
import json
from pathlib import Path
import re
import shutil
import subprocess

ROOT = Path(__file__).resolve().parent.parent


def mod_slug(mod_name: str) -> str:
    return mod_name.replace("/", "-")


def parse_errors_md(path: Path) -> list[dict]:
    rows = []
    category = ""
    for line in path.read_text(encoding="utf-8").splitlines():
        if line.startswith("## "):
            category = line[3:].strip()
        elif line.startswith("| E") or line.startswith("| W"):
            parts = [p.strip() for p in line.strip("|").split("|")]
            if len(parts) >= 4:
                rows.append({
                    "code": parts[0],
                    "category": category,
                    "name": parts[1],
                    "message": parts[2].strip("`"),
                    "suggestion": parts[3],
                })
    # Append W101-W105 lint warnings from FMT.md / compiler/lint.pleb
    lint_warnings = [
        ("W101", "W1xx — lint warnings", "non-snake local variable", "local variable xY should be snake_case", "rename using lowercase letters and underscores"),
        ("W102", "W1xx — lint warnings", "non-CamelCase type name", "type name my_type should be CamelCase", "rename to CamelCase without underscores"),
        ("W103", "W1xx — lint warnings", "non-snake function name", "function name myFunc should be snake_case", "rename using lowercase letters and underscores"),
        ("W104", "W1xx — lint warnings", "non-screaming-snake constant", "const name maxRetries should be SCREAMING_SNAKE", "rename using uppercase letters and underscores"),
        ("W105", "W1xx — lint warnings", "all-caps acronym in identifier", "identifier HTTPServer contains an all-caps acronym longer than 2 letters", "capitalize only the first letter of the acronym (e.g. HttpServer)"),
    ]
    existing = {r["code"] for r in rows}
    for code, cat, name, msg, sug in lint_warnings:
        if code not in existing:
            rows.append({"code": code, "category": cat, "name": name, "message": msg, "suggestion": sug})
    return rows


def parse_blog_post(path: Path) -> dict:
    raw = path.read_text(encoding="utf-8")
    meta: dict[str, str] = {}
    body = raw
    if raw.startswith("---\n"):
        end = raw.find("\n---\n", 4)
        if end != -1:
            for line in raw[4:end].splitlines():
                if ":" in line:
                    k, v = line.split(":", 1)
                    meta[k.strip()] = v.strip()
            body = raw[end + 5:]
    title = meta.get("title", path.stem.replace("-", " ").title())
    date = meta.get("date", "2027-01-01")
    summary = meta.get("summary", "")
    return {"slug": path.stem, "title": title, "date": date, "summary": summary, "body": body}


def md_to_html(md_text: str, link_map: dict[str, str] | None = None) -> str:
    lines = md_text.splitlines()
    out = []
    in_code = False
    code_lang = ""
    code_buf = []
    in_ul = False
    in_table = False

    def flush_list():
        nonlocal in_ul
        if in_ul:
            out.append("</ul>")
            in_ul = False

    def flush_table():
        nonlocal in_table
        if in_table:
            out.append("</tbody></table>")
            in_table = False

    active_link_map = link_map if link_map is not None else {
        "QUICKSTART.md": "../quickstart/index.html",
        "GUIDE.md": "../guide/index.html",
        "LAWS.md": "../laws/index.html",
        "PROOFS.md": "../proofs/index.html",
        "STD.md": "../../pkg/index.html",
        "ERRORS.md": "../errors/index.html",
        "SPEC.md": "../spec/index.html",
        "GRAMMAR.md": "../spec/index.html",
        "FMT.md": "../spec/index.html",
        "/llm/lang-brief.md": "../../llm/lang-brief.md",
    }

    def inline_fmt(s: str) -> str:
        def replace_link(m: re.Match) -> str:
            label, url = m.group(1), m.group(2)
            if url.startswith("https://"):
                return f'<a href="{url}">{label}</a>'
            if url in active_link_map:
                return f'<a href="{active_link_map[url]}">{label}</a>'
            return m.group(0)

        esc = html.escape(s)
        esc = re.sub(r"\[([^\]]+)\]\(([^)\s]+)\)", replace_link, esc)
        esc = re.sub(r"`([^`]+)`", r"<code>\1</code>", esc)
        esc = re.sub(r"\*\*([^*]+)\*\*", r"<strong>\1</strong>", esc)
        esc = re.sub(r"\*([^*]+)\*", r"<em>\1</em>", esc)
        return esc

    i = 0
    while i < len(lines):
        ln = lines[i]
        if ln.startswith("```"):
            flush_list()
            flush_table()
            if not in_code:
                in_code = True
                code_lang = ln[3:].strip()
                code_buf = []
            else:
                cls = f' class="lang-{html.escape(code_lang)}"' if code_lang else ""
                out.append(f"<pre><code{cls}>{html.escape(chr(10).join(code_buf))}</code></pre>")
                in_code = False
            i += 1
            continue
        if in_code:
            code_buf.append(ln)
            i += 1
            continue
        if ln.startswith("|") and "|" in ln[1:]:
            flush_list()
            cells = [c.strip() for c in ln.strip("|").split("|")]
            if not in_table:
                in_table = True
                out.append("<table><thead><tr>" + "".join(f"<th>{inline_fmt(c)}</th>" for c in cells) + "</tr></thead><tbody>")
                if i + 1 < len(lines) and set(lines[i + 1].replace("|", "").replace("-", "").replace(":", "").strip()) == set():
                    i += 1
            else:
                out.append("<tr>" + "".join(f"<td>{inline_fmt(c)}</td>" for c in cells) + "</tr>")
            i += 1
            continue
        flush_table()
        if ln.startswith("# "):
            flush_list()
            out.append(f"<h1>{inline_fmt(ln[2:])}</h1>")
        elif ln.startswith("## "):
            flush_list()
            hid = re.sub(r"[^a-z0-9]+", "-", ln[3:].lower()).strip("-")
            out.append(f'<h2 id="{hid}">{inline_fmt(ln[3:])}</h2>')
        elif ln.startswith("### "):
            flush_list()
            hid = re.sub(r"[^a-z0-9]+", "-", ln[4:].lower()).strip("-")
            out.append(f'<h3 id="{hid}">{inline_fmt(ln[4:])}</h3>')
        elif ln.startswith("> "):
            flush_list()
            out.append(f"<blockquote><p>{inline_fmt(ln[2:])}</p></blockquote>")
        elif ln.startswith("- ") or ln.startswith("* "):
            if not in_ul:
                out.append("<ul>")
                in_ul = True
            out.append(f"<li>{inline_fmt(ln[2:])}</li>")
        elif ln.strip() == "":
            flush_list()
        else:
            flush_list()
            out.append(f"<p>{inline_fmt(ln)}</p>")
        i += 1
    flush_list()
    flush_table()
    return "\n".join(out)


CSS = """
:root {
  color-scheme: light;
  --bg: #fdf7ef; --bg-panel: #f5ede2; --bg-code: #efe5d8;
  --border: #ddd2c4; --text: #2e2d2b; --muted: #66635d;
  --accent: #565c2e; --accent-soft: #e9eed8; --accent-fg: #fdf7ef;
  --law: #6d5685; --law-soft: #ece4f3; --law-border: #cbbcd9;
  --mono: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace;
}
:root[data-theme="dark"] {
  color-scheme: dark;
  --bg: #161715; --bg-panel: #1f201d; --bg-code: #272924;
  --border: #373932; --text: #f3efe6; --muted: #a4a69d;
  --accent: #b5bf72; --accent-soft: #2a2e1e; --accent-fg: #161715;
  --law: #b59dce; --law-soft: #2d2635; --law-border: #4f4060;
}
* { box-sizing: border-box; }
body { margin: 0; background: var(--bg); color: var(--text); font: 15px/1.6 system-ui, -apple-system, sans-serif; }
a { color: var(--accent); text-decoration: none; }
a:hover { text-decoration: underline; }
header.topbar { position: sticky; top: 0; z-index: 20; display: flex; align-items: center; gap: 20px; padding: 12px 24px; background: var(--bg-panel); border-bottom: 1px solid var(--border); }
header.topbar .brand { font-weight: 700; font-size: 18px; color: var(--text); letter-spacing: 0.4px; }
header.topbar nav { display: flex; gap: 16px; flex-wrap: wrap; }
header.topbar nav a { color: var(--muted); }
header.topbar nav a:hover { color: var(--text); text-decoration: none; }
header.topbar .spacer { flex: 1; }
header.topbar input.search { background: var(--bg); color: var(--text); border: 1px solid var(--border); border-radius: 6px; padding: 6px 10px; width: 240px; }
header.topbar input.search:focus { outline: 1px solid var(--accent); border-color: var(--accent); }
.theme-btn { background: var(--bg); color: var(--muted); border: 1px solid var(--border); border-radius: 6px; padding: 5px 10px; font-size: 13px; cursor: pointer; white-space: nowrap; }
.theme-btn:hover { color: var(--text); border-color: var(--accent); }
.layout-3col { display: grid; grid-template-columns: 260px minmax(0, 1fr) 230px; min-height: calc(100vh - 53px); }
.sidebar-left { background: var(--bg-panel); border-right: 1px solid var(--border); padding: 16px; overflow-y: auto; max-height: calc(100vh - 53px); position: sticky; top: 53px; }
.sidebar-right { border-left: 1px solid var(--border); padding: 16px; overflow-y: auto; max-height: calc(100vh - 53px); position: sticky; top: 53px; font-size: 13px; }
.main-content { padding: 28px 36px; max-width: 960px; }
.container { max-width: 1080px; margin: 0 auto; padding: 28px 24px; }
.pkg-link { display: flex; justify-content: space-between; align-items: center; padding: 5px 8px; border-radius: 5px; font-family: var(--mono); font-size: 13px; color: var(--text); }
.pkg-link:hover, .pkg-link.active { background: var(--accent-soft); text-decoration: none; }
.badge { display: inline-block; padding: 2px 8px; border-radius: 999px; font-size: 12px; font-family: var(--mono); }
.badge-law { background: var(--law-soft); color: var(--law); border: 1px solid var(--law-border); }
.badge-kind { background: var(--accent-soft); color: var(--accent); margin-right: 8px; }
.card-grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(260px, 1fr)); gap: 14px; margin: 18px 0; }
.card { background: var(--bg-panel); border: 1px solid var(--border); border-radius: 8px; padding: 16px; }
.decl { border: 1px solid var(--border); border-radius: 8px; padding: 14px 16px; margin: 12px 0; background: var(--bg-panel); }
.decl-head { display: flex; justify-content: space-between; align-items: baseline; gap: 12px; }
.decl-line { color: var(--muted); font-family: var(--mono); font-size: 12px; }
pre { background: var(--bg-code); border: 1px solid var(--border); border-radius: 6px; padding: 12px 14px; overflow-x: auto; font-family: var(--mono); font-size: 13px; line-height: 1.5; }
code { font-family: var(--mono); font-size: 13px; background: var(--bg-code); padding: 1px 5px; border-radius: 4px; }
pre code { background: none; padding: 0; }
table { width: 100%; border-collapse: collapse; margin: 14px 0; font-size: 14px; }
th, td { border: 1px solid var(--border); padding: 8px 10px; text-align: left; }
th { background: var(--bg-panel); }
.outline-group { margin-bottom: 12px; }
.outline-group h4 { margin: 0 0 6px; color: var(--muted); text-transform: uppercase; font-size: 11px; letter-spacing: 0.7px; }
.outline-group a { display: block; padding: 2px 0; font-family: var(--mono); color: var(--text); white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.prose { max-width: 760px; }
.post-meta { color: var(--muted); font-size: 13px; margin: -6px 0 22px; }
.post-card { background: var(--bg-panel); border: 1px solid var(--border); border-radius: 8px; padding: 18px 20px; margin: 14px 0; }
.post-card h2 { margin: 0 0 6px; font-size: 19px; }
.post-card p { margin: 6px 0 0; color: var(--muted); }
blockquote { margin: 14px 0; padding: 8px 14px; border-left: 3px solid var(--accent); background: var(--bg-panel); border-radius: 0 6px 6px 0; }
blockquote p { margin: 0; }
.nav-toggle { display: none; }
@media (max-width: 1024px) { .layout-3col { grid-template-columns: 220px 1fr; } .sidebar-right { display: none; } }
@media (max-width: 860px) {
  header.topbar { flex-wrap: wrap; gap: 10px; padding: 10px 14px; }
  header.topbar .brand { order: 1; margin-right: auto; }
  header.topbar .spacer { display: none; }
  #theme-toggle { order: 2; }
  .nav-toggle { display: inline-block; order: 3; }
  header.topbar input.search { display: none; order: 4; width: 100%; }
  header.topbar nav { display: none; order: 5; width: 100%; gap: 8px 14px; padding: 8px 0 4px; border-top: 1px solid var(--border); }
  header.topbar.nav-open input.search { display: block; }
  header.topbar.nav-open nav { display: flex; }
  .layout-3col { grid-template-columns: 1fr; }
  .sidebar-left { position: static; max-height: 220px; border-right: none; border-bottom: 1px solid var(--border); }
  .main-content, .container { padding: 18px 16px; }
  table { display: block; overflow-x: auto; -webkit-overflow-scrolling: touch; }
  h1 { font-size: 26px; line-height: 1.25; }
}
"""

SEARCH_JS = """
document.addEventListener("keydown", function(e) {
  if (e.key === "/" && document.activeElement.tagName !== "INPUT") {
    var box = document.getElementById("quick-search");
    if (box) { e.preventDefault(); box.focus(); }
  }
});
function filterItems(inputId, selector) {
  var q = (document.getElementById(inputId).value || "").toLowerCase().trim();
  document.querySelectorAll(selector).forEach(function(el) {
    var hay = (el.getAttribute("data-search") || el.textContent).toLowerCase();
    el.style.display = (!q || hay.indexOf(q) >= 0) ? "" : "none";
  });
}
(function() {
  var btn = document.getElementById("theme-toggle");
  if (!btn) return;
  function sync() {
    btn.textContent = document.documentElement.dataset.theme === "dark" ? "Light" : "Dark";
  }
  sync();
  btn.addEventListener("click", function() {
    var next = document.documentElement.dataset.theme === "dark" ? "light" : "dark";
    document.documentElement.dataset.theme = next;
    try { localStorage.setItem("pleb-theme", next); } catch (e) {}
    sync();
  });
})();
(function() {
  var header = document.getElementById("topbar");
  var btn = document.getElementById("nav-toggle");
  if (!header || !btn) return;
  btn.addEventListener("click", function() {
    var open = header.classList.toggle("nav-open");
    btn.setAttribute("aria-expanded", open ? "true" : "false");
    btn.textContent = open ? "Close" : "Menu";
  });
})();
"""


def page_shell(title: str, root_rel: str, body: str, active_nav: str = "") -> str:
    def nav_link(href: str, label: str, key: str) -> str:
        style = ' style="color:var(--accent);font-weight:600"' if active_nav == key else ""
        return f'<a href="{root_rel}{href}"{style}>{label}</a>'

    return f"""<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>{html.escape(title)} — Pleb</title>
<link rel="alternate" type="application/rss+xml" title="Pleb Blog" href="{root_rel}blog/feed.xml">
<style>{CSS}</style>
<script>(function(){{try{{if(localStorage.getItem("pleb-theme")==="dark")document.documentElement.dataset.theme="dark";}}catch(e){{}}}})();</script>
</head>
<body>
<header class="topbar" id="topbar">
  <a class="brand" href="{root_rel}index.html">Pleb</a>
  <nav id="site-nav">
    {nav_link("docs/index.html", "Docs", "docs")}
    {nav_link("docs/quickstart/index.html", "Quickstart", "quickstart")}
    {nav_link("docs/guide/index.html", "Guide", "guide")}
    {nav_link("docs/laws/index.html", "Laws", "laws")}
    {nav_link("docs/proofs/index.html", "Proofs", "proofs")}
    {nav_link("pkg/index.html", "Packages", "pkg")}
    {nav_link("docs/errors/index.html", "Errors", "errors")}
    {nav_link("docs/benchmarks/index.html", "Benchmarks", "benchmarks")}
    {nav_link("blog/index.html", "Blog", "blog")}
    <a href="https://play.pleblang.org">Playground</a>
    <a href="{root_rel}llms.txt">llms.txt</a>
    <a href="https://github.com/pleblang/pleb-examples">Examples</a>
    <a href="https://github.com/pleblang/pleb">GitHub</a>
  </nav>
  <span class="spacer"></span>
  <input id="quick-search" class="search" type="search" placeholder="Search (press /)..." oninput="filterItems('quick-search', '.searchable')">
  <button id="theme-toggle" class="theme-btn" type="button" aria-label="Toggle color theme">Dark</button>
  <button id="nav-toggle" class="theme-btn nav-toggle" type="button" aria-label="Toggle navigation menu" aria-expanded="false">Menu</button>
</header>
{body}
<script>{SEARCH_JS}</script>
</body>
</html>
"""


LANG_BRIEF_MD = """# Pleb Language Brief (LLM Reference)

Pleb is a statically-typed, self-hosted systems/app language with minimal syntax, borrow checking with CoW value semantics, total `err` channel (S4), acyclic call graph (no recursion, S3), canonical `pleb fmt` (S7), and Lean `4.34.0`-replayed `law`/`proof` blocks.

## Types & Literals
- Primitives: `int` (arbitrary precision, i64 fast path), `float` (f64), `bool`, `byte` (`0x00`..`0xff`), `str` (UTF-8), `err` (`noerr`, `error("fmt %s %d", a, b)`).
- String escapes: `\"`, `\\`, `\n`, `\r`, `\t`. Other escapes raise `E302`.
- Containers (no user generics): `list<T>`, `map<K, V>`, `opt<T>` (`opt.none`, `opt.some(v)`), `channel<T>`, `handle<T>`.
- Map literal requires explicit type: `m := map<str, int>{"a": 1}`. Empty typed container: `xs: list<int>`.
- User types: `type Alias = T`, `struct S { f: T, }`, `choice C { v1, v2(int), }`. No `&`/`&mut` inside structs (`E033`) or returns (`E034`).
- Match `choice` with expression-only `case x { v1 => expr1, v2(n) => expr2 }` (arms are expressions, NOT `{ stmt }` blocks).

## Ownership, Borrowing & S4 Errors
- Move by default; call `.clone()` to retain a value across a move (`E038`).
- Cannot borrow a temporary (`&[1]`, `&s.bytes()` raises `E035`): bind to a local variable first.
- Cannot simultaneously borrow `&mut xs` and `&xs` (`xs.push(xs[i].clone())` raises `E032`): bind `v := xs[i].clone()` then `xs.push(v)`.
- Option narrowing (`E001`): always access `.value` inside `if o.is_some { v := o.value ... }` (bind once, never combine with `&&`, never access after early `if !o.is_some { return }`).
- Total error channel (`E005`): every `err` variable MUST be compared directly against `noerr` (`e != noerr` / `e == noerr`) or returned from the same block. Never ignore an `err` or combine two `err` checks with `||` in a way that short-circuits checking the second.
- Division/modulo (`E014`): divisor must be a nonzero literal or a bare local variable guarded by `if d == 0 { ... }`.
- No recursion (`E106`): use `for` loops (`for i := 0; i < n; i = i + 1`, `for cond`, `for`, `for x in xs`).
- Anonymous functions `func(x: int) int { return x + 1 }` cannot capture outer variables.

## Laws & Proofs
- Only loop-free functions without `map` types can appear in `law` (`E209`/`E208`).
- Test-like form: `law name(x: int) { pred(x) }` (optional `proof { auto }` synthesizes explicit `case`/`cases`/`done` certificates replayed by Lean `4.34.0`).
- Explicit form: `case <bool_cond> { ... }`, `cases <var> { case <ctor> { ... } }`, `induct <var> { ... }` with `ih(...)`. Match exact guard shapes (`< 1` vs `>= 1`).
- `pleb test` reports `PROVED` laws, `ENFORCED` VM `check law`s, and `PASS`/`FAIL` `test_*` functions.
- Two-tier VM enforcement (`--vm`): `check law name(x: float, m: map<str, int>) { ... }` and top-of-`for` `invariant { cond }` run deterministically (canonical NaN, virtual clock, `--seed`, `--fuel`) and are never labeled `PROVED`.

## Minimal Working Example

```pleb
import std/io

func clamp_nonneg(x: int) int {
    if x < 0 { return 0 }
    return x
}

law clamp_nonneg_ge_zero(x: int) {
    clamp_nonneg(x) >= 0
}

func main() err {
    return io::print("ok " + clamp_nonneg(-5).to_str())
}
```

## CLI & Modules (`pleb.toml` v2)
- `pleb check [--lint|--certificates|--std] [--format json]`, `pleb build [--vm] [-O0|-O1|-O2]`, `pleb run [--vm]`, `pleb test [--vm] [--seed N] [--cases N] [--fuel N] [--format json]`, `pleb fmt`, `pleb lsp`, `pleb doc [--format json --std]`.
- `pleb init [--ai] [--claude] <module>`, `pleb get <mod>@<ver>`, `pleb mod {tidy,verify,vendor,graph,why}`.
"""


def build_std_index_md(modules: list[dict]) -> str:
    short_desc = {
        "std": "prelude",
        "std/io": "files/stdio",
        "std/process": "args/exec/exit",
        "std/list": "list helpers",
        "std/map": "map helpers",
        "std/sync": "chan/spawn/Mutex/WG/Sem/Once",
        "std/task": "M:N tasks (spawn/yield/workers)",
        "std/hash": "fast hashing",
        "std/math/bits": "bitwise/rot/clz",
        "std/unicode": "rune classes",
        "std/utf8": "UTF-8 codec",
        "std/bytes": "byte buffers",
        "std/str": "strings/Builder",
        "std/json": "JSON codec",
        "std/sort": "sort/bsearch",
        "std/slices": "slice utils",
        "std/maps": "map utils",
        "std/heap": "MinHeap/PQ",
        "std/strconv": "int/float/bool parse",
        "std/flag": "CLI flags",
        "std/time": "Instant/RFC3339/sleep",
        "std/fmt": "format/pad/hex",
        "std/path": "POSIX paths/glob",
        "std/os": "fd/stat/walk/env/pid",
        "std/bufio": "buffered Reader/Writer",
        "std/log": "structured logger",
        "std/math": "IEEE754 trig/exp/sqrt",
        "std/math/rand": "deterministic RNG",
        "std/encoding/binary": "LE/BE/varint",
        "std/encoding/hex": "hex codec",
        "std/encoding/base64": "base64/URL codec",
        "std/encoding/csv": "RFC4180 CSV",
        "std/encoding/toml": "TOML codec",
        "std/encoding/json": "typed JSON helpers",
        "std/compress/zlib": "RFC1950 zlib",
        "std/compress/flate": "RFC1951 DEFLATE",
        "std/compress/gzip": "RFC1952 gzip/CRC32",
        "std/archive/tar": "USTAR/PAX tar",
        "std/archive/zip": "PKZIP archive",
        "std/crypto/rand": "CSPRNG",
        "std/crypto/sha256": "SHA-256",
        "std/crypto/sha512": "SHA-512",
        "std/crypto/hmac": "HMAC/HKDF",
        "std/crypto/aes": "AES-128/256-GCM",
        "std/crypto/chacha20": "ChaCha20-Poly1305",
        "std/crypto/ed25519": "Ed25519/X25519",
        "std/crypto/p256": "ECDSA P-256 signing",
        "std/crypto/keys": "PEM certificates/keys",
        "std/net": "TCP/UDP/poll + Linux epoll",
        "std/net/url": "RFC3986 URL",
        "std/crypto/tls": "RFC 8446 TLS 1.3 server",
        "std/net/http": "HTTP/1.1 client/server/SSE",
        "std/regexp": "Thompson NFA regex",
        "std/html": "HTML escape/strip",
        "std/template": "auto-escaped templates",
        "std/testing": "test assertions/bench",
        "std/image": "RGBA canvas/draw",
        "std/image/png": "PNG codec",
        "std/window": "X11/Win32/headless framebuffer",
    }
    lines = ["# Pleb Stdlib Index (59 modules; [N]=Lean laws)", ""]
    for m in modules:
        name = m["module"]
        ln = len(m["laws"])
        desc = short_desc.get(name, "module")
        tag = f" [{ln}]" if ln else ""
        lines.append(f"{name}{tag}: {desc}")
    return "\n".join(lines) + "\n"


def build_pkg_md(mod: dict) -> str:
    name = mod["module"]
    lines = [f"# `{name}`", ""]
    if mod["summary"]:
        lines.append(mod["summary"])
        lines.append("")
    if mod["laws"]:
        lines.append(f"Verified laws (Lean 4.34.0 replayed): **{len(mod['laws'])}**")
        lines.append("")
    if mod["types"]:
        lines.append("## Types")
        for t in mod["types"]:
            lines.append(f"- `{t['kind']} {t['name']}` (L{t['line']}): {t['doc'].splitlines()[0] if t['doc'] else ''}")
        lines.append("")
    if mod["functions"]:
        lines.append("## Functions")
        for f in mod["functions"]:
            doc1 = f["doc"].splitlines()[0] if f["doc"] else ""
            lines.append(f"- `{f['signature']}`" + (f" — {doc1}" if doc1 else ""))
        lines.append("")
    if mod["laws"]:
        lines.append("## Verified Laws")
        for lw in mod["laws"]:
            lines.append(f"- `law {lw['name']}` (L{lw['line']})")
        lines.append("")
    if mod.get("check_laws"):
        lines.append("## VM-Enforced Laws")
        for lw in mod["check_laws"]:
            lines.append(f"- `check law {lw['name']}` (L{lw['line']})")
        lines.append("")
    return "\n".join(lines)


def render_pkg_sidebar(modules: list[dict], active_mod: str, root_rel: str) -> str:
    items = []
    for m in modules:
        name = m["module"]
        slug = mod_slug(name)
        cls = "pkg-link searchable active" if name == active_mod else "pkg-link searchable"
        ln = len(m["laws"])
        badge = f'<span class="badge badge-law">{ln}</span>' if ln else ""
        items.append(
            f'<a class="{cls}" data-search="{html.escape(name)}" href="{root_rel}pkg/{slug}/index.html">'
            f'<span>{html.escape(name)}</span>{badge}</a>'
        )
    return '<aside class="sidebar-left"><h3 style="margin-top:0">Packages (59)</h3>' + "\n".join(items) + "</aside>"


def render_pkg_page(mod: dict, modules: list[dict]) -> str:
    name = mod["module"]
    root_rel = "../../"
    left = render_pkg_sidebar(modules, name, root_rel)
    law_count = len(mod["laws"])
    badge = (
        f'<span class="badge badge-law">✓ {law_count} Lean-replayed laws</span>'
        if law_count
        else '<span class="badge">bundled module</span>'
    )
    center = [
        '<main class="main-content">',
        f'<div style="display:flex;align-items:center;gap:12px;flex-wrap:wrap"><h1 style="margin:0">{html.escape(name)}</h1>{badge}</div>',
        f'<p style="color:var(--muted)">{html.escape(mod["summary"] or "Bundled Pleb standard library module.")}</p>',
        f'<p>LLM compact spec: <a href="{root_rel}llm/pkg/{mod_slug(name)}.md">/llm/pkg/{mod_slug(name)}.md</a></p>',
    ]
    outline = ['<aside class="sidebar-right">']

    def add_section(sec_id: str, title: str, items: list[dict], is_law: bool = False, is_check_law: bool = False):
        if not items:
            return
        center.append(f'<h2 id="{sec_id}">{title} ({len(items)})</h2>')
        outline.append(f'<div class="outline-group"><h4>{title}</h4>')
        for it in items:
            aid = f"{sec_id}-{it['name']}"
            outline.append(f'<a href="#{html.escape(aid)}">{html.escape(it["name"])}</a>')
            doc_html = f'<p style="margin:6px 0 8px">{html.escape(it["doc"])}</p>' if it["doc"] else ""
            if is_law:
                kind_badge = '<span class="badge badge-law">law</span>'
            elif is_check_law:
                kind_badge = '<span class="badge badge-kind">check law</span>'
            else:
                kind_badge = f'<span class="badge badge-kind">{html.escape(it["kind"])}</span>'
            center.append(
                f'<div class="decl searchable" id="{html.escape(aid)}" data-search="{html.escape(it["name"] + " " + it["signature"])}">'
                f'<div class="decl-head"><div>{kind_badge}<strong>{html.escape(it["name"])}</strong></div>'
                f'<span class="decl-line">line {it["line"]}</span></div>'
                f'{doc_html}<pre><code>{html.escape(it["signature"])}</code></pre></div>'
            )
        outline.append("</div>")

    add_section("types", "Types", mod["types"])
    add_section("constants", "Constants", mod["constants"])
    add_section("functions", "Functions", mod["functions"])
    add_section("laws", "Verified Laws", mod["laws"], is_law=True)
    add_section("check-laws", "VM-Enforced Laws", mod.get("check_laws", []), is_check_law=True)
    center.append("</main>")
    outline.append("</aside>")
    body = f'<div class="layout-3col">{left}{"".join(center)}{"".join(outline)}</div>'
    return page_shell(name, root_rel, body, active_nav="pkg")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--pleb", type=Path, default=Path.home() / ".local" / "bin" / "pleb")
    parser.add_argument("--out", type=Path, default=ROOT / "docs-site" / "dist")
    ns = parser.parse_args()
    pleb = ns.pleb.resolve()
    out = ns.out.resolve()

    res = subprocess.run(
        [str(pleb), "doc", "--format", "json", "--std"],
        capture_output=True,
        text=True,
        check=False,
        timeout=120,
    )
    if res.returncode != 0:
        raise RuntimeError(f"pleb doc --format json --std failed:\n{res.stderr}")
    doc_data = json.loads(res.stdout)
    modules = doc_data["modules"]
    errors_list = parse_errors_md(ROOT / "guide" / "ERRORS.md")

    if out.exists():
        shutil.rmtree(out)
    for sub in ("docs", "docs/quickstart", "docs/guide", "docs/laws", "docs/proofs", "docs/spec", "docs/errors", "docs/benchmarks", "blog", "pkg", "llm", "llm/pkg"):
        (out / sub).mkdir(parents=True, exist_ok=True)

    total_laws = sum(len(m["laws"]) for m in modules)
    total_funcs = sum(len(m["functions"]) for m in modules)

    # 1. Human landing & /docs/ hub
    hub_body = f"""<div class="container">
  <h1>Pleb</h1>
  <p>Statically typed, self-hosted systems language with ownership and borrowing, explicit <code>(value, err)</code> errors,
  canonical formatting (<code>pleb fmt</code>), and loop-free <code>law</code> specs replayed in Lean <code>4.34.0</code>.</p>
  <div class="card-grid">
    <div class="card"><h3>59 Stdlib Modules</h3><p>{total_funcs} functions across I/O, OS, TCP/UDP/HTTP, TLS 1.3, crypto, tasks, compression, regex, PNG, and X11/Win32 windows.</p><a href="{{rel}}pkg/index.html">Packages</a></div>
    <div class="card"><h3>{total_laws} Stdlib Laws</h3><p>Checked by the compiler and replayed in Lean <code>4.34.0</code>, alongside 77 soundness theorems.</p><a href="{{rel}}docs/spec/index.html">Spec</a></div>
    <div class="card"><h3>Direct Native Output</h3><p>Emits ELF64 and PE32+ binaries without LLVM, a C compiler, or an external linker. <code>v0.9</code> targets <code>linux-x86_64</code> and <code>windows-x86_64</code>; macOS Tier 1 and deterministic <code>--vm</code> optimizations land in <code>v0.9.x</code>.</p><a href="{{rel}}docs/benchmarks/index.html">Benchmarks</a></div>
    <div class="card"><h3>Tooling &amp; Reference</h3><p>Built-in <code>pleb lsp</code>, <code>--format json</code> diagnostics, and compact <code>/llms.txt</code> reference files.</p><a href="{{rel}}llms.txt">/llms.txt</a></div>
  </div>
  <h2>Quick Start</h2>
  <pre><code>curl -fsSL https://pleblang.org/install.sh | sh</code></pre>
  <pre><code class="lang-pleb">import std/io

func main() err {{
    return io::print("hello from Pleb!")
}}</code></pre>
  <p><a href="https://play.pleblang.org">Playground</a> &middot; <a href="{{rel}}docs/quickstart/index.html">Quickstart</a> &middot; <a href="https://github.com/pleblang/pleb-examples">Examples</a></p>
  <h2>Documentation</h2>
  <ul>
    <li><a href="https://play.pleblang.org">Playground</a>: run, format, check, and prove laws in the browser</li>
    <li><a href="{{rel}}docs/quickstart/index.html">Quickstart</a>: install, first law, errors, and build</li>
    <li><a href="{{rel}}docs/guide/index.html">Language Guide</a>: types, ownership, errors, laws, concurrency, modules</li>
    <li><a href="{{rel}}docs/laws/index.html">Laws</a>: compile-time invariants checked across all inputs</li>
    <li><a href="{{rel}}docs/proofs/index.html">Proofs (advanced)</a>: explicit proof tactics, induction, and Lean 4.34.0 certificate replay</li>
    <li><a href="{{rel}}pkg/index.html">Packages (/pkg/)</a>: 59 standard library modules</li>
    <li><a href="{{rel}}docs/errors/index.html">Errors</a>: {len(errors_list)} error and warning codes (E001–E306, W101–W105)</li>
    <li><a href="{{rel}}docs/spec/index.html">Spec, Grammar &amp; Format</a>: S1–S7</li>
    <li><a href="{{rel}}docs/benchmarks/index.html">Benchmarks</a></li>
    <li><a href="{{rel}}blog/index.html">Blog</a>: engineering write-ups on the compiler, proofs, and runtime</li>
    <li><a href="https://github.com/pleblang/pleb-examples">Examples</a> &middot; <a href="https://github.com/pleblang/tree-sitter-pleb">tree-sitter-pleb</a> &middot; <a href="https://github.com/pleblang/pleb-vscode">pleb-vscode</a> &middot; <a href="https://github.com/pleblang/pleb-mcp">pleb-mcp</a></li>
  </ul>
</div>"""
    (out / "index.html").write_text(page_shell("Home", "./", hub_body.replace("{rel}", "./"), "docs"), encoding="utf-8")
    (out / "docs" / "index.html").write_text(page_shell("Docs", "../", hub_body.replace("{rel}", "../"), "docs"), encoding="utf-8")

    # 2. Rendered markdown docs pages
    qs_path = ROOT / "guide" / "QUICKSTART.md"
    qs_html = '<div class="container">' + md_to_html(qs_path.read_text(encoding="utf-8") if qs_path.exists() else "# Quickstart") + "</div>"
    (out / "docs" / "quickstart" / "index.html").write_text(page_shell("Quickstart", "../../", qs_html, "quickstart"), encoding="utf-8")

    guide_html = '<div class="container">' + md_to_html((ROOT / "guide" / "GUIDE.md").read_text(encoding="utf-8")) + "</div>"
    (out / "docs" / "guide" / "index.html").write_text(page_shell("Language Guide", "../../", guide_html, "guide"), encoding="utf-8")

    laws_path = ROOT / "guide" / "LAWS.md"
    laws_html = '<div class="container">' + md_to_html(laws_path.read_text(encoding="utf-8") if laws_path.exists() else "# Laws") + "</div>"
    (out / "docs" / "laws" / "index.html").write_text(page_shell("Laws", "../../", laws_html, "laws"), encoding="utf-8")

    proofs_path = ROOT / "guide" / "PROOFS.md"
    proofs_html = '<div class="container">' + md_to_html(proofs_path.read_text(encoding="utf-8") if proofs_path.exists() else "# Proofs") + "</div>"
    (out / "docs" / "proofs" / "index.html").write_text(page_shell("Proofs", "../../", proofs_html, "proofs"), encoding="utf-8")

    spec_parts = []
    for fname in ("SPEC.md", "GRAMMAR.md", "FMT.md"):
        p = ROOT / "guide" / fname
        if p.exists():
            spec_parts.append(md_to_html(p.read_text(encoding="utf-8")))
    (out / "docs" / "spec" / "index.html").write_text(
        page_shell("Specification", "../../", '<div class="container">' + "<hr>".join(spec_parts) + "</div>", "docs"),
        encoding="utf-8",
    )

    bm_path = ROOT / "docs" / "BENCHMARKS.md"
    bm_html = '<div class="container">' + md_to_html(bm_path.read_text(encoding="utf-8") if bm_path.exists() else "# Benchmarks") + "</div>"
    (out / "docs" / "benchmarks" / "index.html").write_text(page_shell("Benchmarks", "../../", bm_html, "benchmarks"), encoding="utf-8")

    # 2b. Blog index, posts, and RSS 2.0 feed
    blog_link_map = {
        "/docs/laws/": "../../docs/laws/index.html",
        "/docs/proofs/": "../../docs/proofs/index.html",
        "/docs/benchmarks/": "../../docs/benchmarks/index.html",
        "/docs/quickstart/": "../../docs/quickstart/index.html",
        "/docs/guide/": "../../docs/guide/index.html",
        "/docs/spec/": "../../docs/spec/index.html",
        "/docs/errors/": "../../docs/errors/index.html",
        "/pkg/": "../../pkg/index.html",
        "/llms.txt": "../../llms.txt",
    }
    blog_dir = ROOT / "blog"
    blog_posts = []
    if blog_dir.is_dir():
        for bp in sorted(blog_dir.glob("*.md")):
            blog_posts.append(parse_blog_post(bp))
        blog_posts.sort(key=lambda p: (p["date"], p["slug"]), reverse=True)

    post_cards = []
    rss_items = []
    for post in blog_posts:
        slug = post["slug"]
        pdir = out / "blog" / slug
        pdir.mkdir(parents=True, exist_ok=True)
        post_html = (
            '<div class="container prose">'
            f'<p class="post-meta"><a href="../index.html">&larr; Blog</a> &middot; {html.escape(post["date"])}</p>'
            f'<h1>{html.escape(post["title"])}</h1>'
            + md_to_html(post["body"], link_map=blog_link_map)
            + '<hr style="border:none;border-top:1px solid var(--border);margin:28px 0 14px">'
            + '<p style="font-size:13px;color:var(--muted)">'
            + '<a href="https://play.pleblang.org">Playground</a> &middot; '
            + '<a href="../../docs/index.html">Docs</a> &middot; '
            + '<a href="https://github.com/pleblang/pleb">GitHub</a> &middot; '
            + '<a href="../feed.xml">RSS</a></p></div>'
        )
        (pdir / "index.html").write_text(page_shell(post["title"], "../../", post_html, "blog"), encoding="utf-8")
        post_cards.append(
            f'<div class="post-card">'
            f'<h2><a href="./{html.escape(slug)}/index.html">{html.escape(post["title"])}</a></h2>'
            f'<div class="post-meta" style="margin:0">{html.escape(post["date"])}</div>'
            f'<p>{html.escape(post["summary"])}</p>'
            f'</div>'
        )
        try:
            dt = datetime.strptime(post["date"], "%Y-%m-%d").replace(tzinfo=timezone.utc)
        except ValueError:
            dt = datetime(2027, 1, 1, tzinfo=timezone.utc)
        post_url = f"https://pleblang.org/blog/{slug}/index.html"
        rss_items.append(
            "    <item>\n"
            f"      <title>{html.escape(post['title'])}</title>\n"
            f"      <link>{html.escape(post_url)}</link>\n"
            f"      <guid>{html.escape(post_url)}</guid>\n"
            f"      <pubDate>{format_datetime(dt)}</pubDate>\n"
            f"      <description>{html.escape(post['summary'])}</description>\n"
            "    </item>"
        )

    blog_index_html = (
        '<div class="container prose">'
        '<h1>Blog</h1>'
        '<p>Engineering write-ups on the Pleb compiler, ownership model, Lean 4 proof replay, and runtime. '
        '<a href="./feed.xml">RSS feed</a></p>'
        + "".join(post_cards)
        + "</div>"
    )
    (out / "blog" / "index.html").write_text(page_shell("Blog", "../", blog_index_html, "blog"), encoding="utf-8")

    rss_xml = (
        '<?xml version="1.0" encoding="UTF-8"?>\n'
        '<rss version="2.0">\n'
        '  <channel>\n'
        '    <title>Pleb Blog</title>\n'
        '    <link>https://pleblang.org/blog/</link>\n'
        '    <description>Engineering write-ups on the Pleb programming language, compiler, proofs, and runtime.</description>\n'
        '    <language>en-us</language>\n'
        + ("\n".join(rss_items) + "\n" if rss_items else "")
        + '  </channel>\n'
        '</rss>\n'
    )
    (out / "blog" / "feed.xml").write_text(rss_xml, encoding="utf-8")

    # 3. Searchable Errors page
    err_rows_html = []
    for e in errors_list:
        skey = f"{e['code']} {e['name']} {e['message']} {e['suggestion']}"
        err_rows_html.append(
            f'<tr class="searchable" data-search="{html.escape(skey)}">'
            f'<td><code>{html.escape(e["code"])}</code></td>'
            f'<td>{html.escape(e["name"])}</td>'
            f'<td><code>{html.escape(e["message"])}</code></td>'
            f'<td>{html.escape(e["suggestion"])}</td></tr>'
        )
    errors_body = (
        '<div class="container"><h1>Error &amp; Warning Codes</h1>'
        '<p>Press <code>/</code> to filter all 41 compiler error codes and 5 linter warnings.</p>'
        '<table><thead><tr><th>Code</th><th>Name</th><th>Example</th><th>Fix</th></tr></thead><tbody>'
        + "\n".join(err_rows_html)
        + "</tbody></table></div>"
    )
    (out / "docs" / "errors" / "index.html").write_text(page_shell("Errors", "../../", errors_body, "errors"), encoding="utf-8")

    # 4. 3-column /pkg/ index & individual module pages
    pkg_cards = []
    for m in modules:
        slug = mod_slug(m["module"])
        ln = len(m["laws"])
        badge = f'<span class="badge badge-law">✓ {ln} laws</span>' if ln else ""
        s1 = (m["summary"].splitlines()[0] if m["summary"] else "Bundled stdlib module.")
        pkg_cards.append(
            f'<div class="card searchable" data-search="{html.escape(m["module"] + " " + s1)}">'
            f'<div style="display:flex;justify-content:space-between;align-items:center">'
            f'<a href="./{slug}/index.html"><strong>{html.escape(m["module"])}</strong></a>{badge}</div>'
            f'<p style="color:var(--muted);font-size:13px;margin:8px 0 0">{html.escape(s1)}</p></div>'
        )
    pkg_index_body = (
        f'<div class="layout-3col">{render_pkg_sidebar(modules, "", "../")}'
        f'<main class="main-content"><h1>Standard Library Packages ({len(modules)})</h1>'
        f'<p>{total_funcs} functions &middot; <span class="badge badge-law">✓ {total_laws} Lean-replayed laws</span></p>'
        f'<div class="card-grid">{"".join(pkg_cards)}</div></main>'
        f'<aside class="sidebar-right"><div class="outline-group"><h4>LLM Mirrors</h4>'
        f'<a href="../llms.txt">/llms.txt</a>'
        f'<a href="../llm/lang-brief.md">/llm/lang-brief.md</a>'
        f'<a href="../llm/std-index.md">/llm/std-index.md</a>'
        f'<a href="../llm/errors.json">/llm/errors.json</a></div></aside></div>'
    )
    (out / "pkg" / "index.html").write_text(page_shell("Packages", "../", pkg_index_body, "pkg"), encoding="utf-8")

    for m in modules:
        slug = mod_slug(m["module"])
        pdir = out / "pkg" / slug
        pdir.mkdir(parents=True, exist_ok=True)
        (pdir / "index.html").write_text(render_pkg_page(m, modules), encoding="utf-8")

    # 5. Machine / LLM endpoints
    std_index_md = build_std_index_md(modules)
    (out / "llm" / "lang-brief.md").write_text(LANG_BRIEF_MD, encoding="utf-8")
    (out / "llm" / "std-index.md").write_text(std_index_md, encoding="utf-8")
    (out / "llm" / "errors.json").write_text(json.dumps({"errors": errors_list}, indent=2) + "\n", encoding="utf-8")

    pkg_mds = []
    llms_lines = [
        "# Pleb Programming Language — LLM Documentation Index",
        "",
        "> Self-hosted compiled language with ownership and borrowing, total S4 `err` channel,",
        "> acyclic call graph (S3), canonical `pleb fmt` (S7), and Lean 4.34.0-replayed `law`/`proof` blocks.",
        "",
        "## Core Briefs",
        "- [Language Brief (/llm/lang-brief.md)](llm/lang-brief.md): complete syntax, ownership, S4 err, proof rules (<= 1,500 tokens)",
        "- [Standard Library Index (/llm/std-index.md)](llm/std-index.md): all 59 bundled modules with law counts (<= 800 tokens)",
        "- [Error Catalog (/llm/errors.json)](llm/errors.json): all 41 compiler error codes + W101-W105 lint warnings",
        "- [Full Combined Brief (/llm/full-brief.md)](llm/full-brief.md): single-file language + stdlib bundle",
        "",
        "## Per-Module Specs",
    ]
    for m in modules:
        slug = mod_slug(m["module"])
        pmd = build_pkg_md(m)
        (out / "llm" / "pkg" / f"{slug}.md").write_text(pmd, encoding="utf-8")
        pkg_mds.append(pmd)
        llms_lines.append(f"- [`{m['module']}`](llm/pkg/{slug}.md)")
    (out / "llms.txt").write_text("\n".join(llms_lines) + "\n", encoding="utf-8")
    (out / "llm" / "full-brief.md").write_text(
        LANG_BRIEF_MD + "\n---\n\n" + std_index_md + "\n---\n\n" + "\n---\n\n".join(pkg_mds),
        encoding="utf-8",
    )

    # 6. Custom domain CNAME & root installer scripts (https://pleblang.org/install.{sh,ps1})
    (out / "CNAME").write_text("pleblang.org\n", encoding="utf-8")
    shutil.copyfile(ROOT / "install.sh", out / "install.sh")
    shutil.copyfile(ROOT / "install.ps1", out / "install.ps1")

    print(
        f"Generated docs-site in {out}: {len(modules)} pkg pages, {total_laws} stdlib laws, "
        f"{len(errors_list)} error codes, and /llms.txt + /llm/* endpoints"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
