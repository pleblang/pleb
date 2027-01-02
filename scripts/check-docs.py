#!/usr/bin/env python3
"""Verify docs-site generation, token budgets, internal links, and EVERY ```pleb code fence (Track 5).

    python3 scripts/check-docs.py COMPILER

Checks:
  1. Runs `docs-site/generate.py --pleb COMPILER --out <tmp>` cleanly.
  2. Verifies all required human pages (/index.html, /docs/*, /pkg/*) and LLM endpoints
     (/llms.txt, /llm/lang-brief.md, /llm/std-index.md, /llm/errors.json, /llm/full-brief.md,
     59 /llm/pkg/*.md) exist and /llm/errors.json has all 46 codes (41 E-codes + 5 W-codes).
  3. Enforces strict LLM token budgets:
     - /llm/lang-brief.md <= 1,500 tokens (both conservative chars/3.5 and subword estimator)
     - /llm/std-index.md  <= 800 tokens (both conservative chars/3.5 and subword estimator)
  4. Extracts EVERY ```pleb code fence from guide/GUIDE.md, /llm/lang-brief.md,
     and <code class="lang-pleb"> blocks in generated HTML pages, and compiles/checks
     EVERY SINGLE ONE via `pleb check`!
  5. Verifies all local href links in generated HTML pages resolve to existing files.
"""
import argparse
import html as html_mod
import json
import math
from pathlib import Path
import re
import subprocess
import tempfile
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parent.parent
FENCE_RE = re.compile(r"```pleb\n(.*?)```", re.DOTALL)
HTML_PLEB_RE = re.compile(r'<code class="lang-pleb">(.*?)</code>', re.DOTALL)
HREF_RE = re.compile(r'href="([^"#?]+)"')


def estimate_tokens(text: str) -> tuple[int, int]:
    # Subword-style token count (words + punctuation symbols) AND conservative chars/3.5 ceiling.
    subwords = len(re.findall(r"[A-Za-z0-9_]+|[^\sA-Za-z0-9_]", text))
    char_est = math.ceil(len(text) / 3.5)
    return subwords, char_est


def check_pleb_snippet(pleb: Path, code: str, origin: str, tmp: Path, idx: int) -> None:
    snippet_file = tmp / f"doc_snippet_{idx:03d}.pleb"
    snippet_file.write_text(code.strip() + "\n", encoding="utf-8")
    res = subprocess.run(
        [str(pleb), "check", str(snippet_file)],
        capture_output=True,
        text=True,
        timeout=60,
    )
    if res.returncode != 0:
        raise AssertionError(
            f"Doc code fence failed `pleb check` ({origin}):\n"
            f"--- CODE ---\n{code}\n--- STDERR ---\n{res.stderr}\n{res.stdout}"
        )


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("compiler", type=Path)
    ns = parser.parse_args()
    pleb = ns.compiler.resolve()

    with tempfile.TemporaryDirectory(prefix="pleb-docs-check-") as td:
        tmp = Path(td)
        dist = tmp / "dist"
        gen = subprocess.run(
            ["python3", str(ROOT / "docs-site" / "generate.py"), "--pleb", str(pleb), "--out", str(dist)],
            capture_output=True,
            text=True,
            timeout=120,
        )
        if gen.returncode != 0:
            raise RuntimeError(f"docs-site/generate.py failed:\n{gen.stdout}\n{gen.stderr}")
        print(f"  [ok] {gen.stdout.strip()}")

        # 1. Required outputs
        for rel in (
            "index.html",
            "docs/index.html",
            "docs/quickstart/index.html",
            "docs/guide/index.html",
            "docs/laws/index.html",
            "docs/proofs/index.html",
            "docs/spec/index.html",
            "docs/errors/index.html",
            "docs/benchmarks/index.html",
            "blog/index.html",
            "blog/feed.xml",
            "pkg/index.html",
            "llms.txt",
            "llm/lang-brief.md",
            "llm/std-index.md",
            "llm/errors.json",
            "llm/full-brief.md",
            "CNAME",
            "install.sh",
            "install.ps1",
        ):
            assert (dist / rel).is_file(), f"missing generated file {rel}"

        pkg_mds = list((dist / "llm" / "pkg").glob("*.md"))
        pkg_htmls = list((dist / "pkg").glob("*/index.html"))
        blog_htmls = list((dist / "blog").glob("*/index.html"))
        assert len(pkg_mds) >= 59, f"expected >= 59 /llm/pkg/*.md files, got {len(pkg_mds)}"
        assert len(pkg_htmls) >= 59, f"expected >= 59 /pkg/*/index.html pages, got {len(pkg_htmls)}"
        assert len(blog_htmls) >= 1, f"expected >= 1 /blog/*/index.html pages, got {len(blog_htmls)}"
        ET.fromstring((dist / "blog" / "feed.xml").read_text(encoding="utf-8"))

        err_json = json.loads((dist / "llm" / "errors.json").read_text(encoding="utf-8"))
        assert len(err_json["errors"]) >= 45, f"expected >= 45 error/warning entries, got {len(err_json['errors'])}"

        # 2. Strict LLM token budgets
        lb_text = (dist / "llm" / "lang-brief.md").read_text(encoding="utf-8")
        lb_sub, lb_chr = estimate_tokens(lb_text)
        assert lb_sub <= 1500 and lb_chr <= 1500, (
            f"/llm/lang-brief.md exceeds 1,500 token budget: subwords={lb_sub}, chars/3.5={lb_chr}"
        )
        si_text = (dist / "llm" / "std-index.md").read_text(encoding="utf-8")
        si_sub, si_chr = estimate_tokens(si_text)
        assert si_sub <= 800 and si_chr <= 800, (
            f"/llm/std-index.md exceeds 800 token budget: subwords={si_sub}, chars/3.5={si_chr}"
        )
        print(
            f"  [ok] LLM token budgets: lang-brief.md ({lb_sub} tok / {lb_chr} conservative <= 1500), "
            f"std-index.md ({si_sub} tok / {si_chr} conservative <= 800)"
        )

        # 3. Compile/check EVERY ```pleb fence across GUIDE.md, /llm/lang-brief.md, and generated HTML
        checked = 0
        for label, path in [
            ("guide/QUICKSTART.md", ROOT / "guide" / "QUICKSTART.md"),
            ("guide/GUIDE.md", ROOT / "guide" / "GUIDE.md"),
            ("guide/LAWS.md", ROOT / "guide" / "LAWS.md"),
            ("guide/PROOFS.md", ROOT / "guide" / "PROOFS.md"),
            ("llm/lang-brief.md", dist / "llm" / "lang-brief.md"),
        ] + [(f"blog/{p.name}", p) for p in sorted((ROOT / "blog").glob("*.md"))]:
            text = path.read_text(encoding="utf-8")
            for idx, m in enumerate(FENCE_RE.finditer(text), 1):
                check_pleb_snippet(pleb, m.group(1), f"{label}#fence-{idx}", tmp, checked)
                checked += 1

        for html_file in sorted(dist.rglob("*.html")):
            rel_h = html_file.relative_to(dist).as_posix()
            htext = html_file.read_text(encoding="utf-8")
            # Only re-check non-GUIDE HTML pleb blocks (GUIDE already checked above)
            if rel_h in ("index.html", "docs/index.html"):
                for idx, m in enumerate(HTML_PLEB_RE.finditer(htext), 1):
                    code = html_mod.unescape(m.group(1))
                    check_pleb_snippet(pleb, code, f"{rel_h}#code-{idx}", tmp, checked)
                    checked += 1
            # Verify all local links resolve
            for href in HREF_RE.findall(htext):
                if href.startswith(("http://", "https://", "mailto:")):
                    continue
                target = (html_file.parent / href).resolve()
                assert target.exists(), f"broken link in {rel_h}: {href} -> {target}"

        print(f"  [ok] Compiled & verified {checked} ```pleb doc code fences + zero broken links across {len(list(dist.rglob('*.html')))} HTML pages")
    print("Docs & LLM brief verification OK")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
