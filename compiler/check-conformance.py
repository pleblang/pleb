#!/usr/bin/env python3
"""Run portable language conformance checks against a Linux compiler."""
import argparse
from pathlib import Path
import re
import subprocess
import tempfile

CORPUS = Path(__file__).resolve().parent.parent / "tests" / "corpus"
DIAGNOSTIC = re.compile(r"^(.*?):(\d+):(\d+): error (E\d{3}): ", re.MULTILINE)
UNDERLINE = re.compile(r"^[ \t]*\|[ \t]*(\^+)[ \t]*$", re.MULTILINE)


def run_compiler(compiler, *arguments, cwd=None, env=None, text=True):
    return subprocess.run(
        [str(compiler), *arguments],
        cwd=cwd,
        env={} if env is None else env,
        capture_output=True,
        text=text,
        timeout=30,
        check=False,
    )


def matches_diagnostic(result, expectation, source_name=None):
    code, span = expectation.split("@", 1)
    line, column, length = span.split(":")
    diagnostic = DIAGNOSTIC.search(result.stderr)
    underline = UNDERLINE.search(result.stderr)
    return (
        result.returncode == 1
        and not result.stdout
        and diagnostic is not None
        and diagnostic.groups()[1:] == (line, column, code)
        and (source_name is None or Path(diagnostic[1]).name == source_name)
        and underline is not None
        and len(underline.group(1)) == int(length)
    )


def check_cases(compiler, scratch, filename, size, variants=(None,)):
    sections = (CORPUS / filename).read_text(encoding="utf-8").split("\n=== ")[1:]
    if len(sections) != size:
        raise ValueError(f"{filename} has {len(sections)} cases, expected {size}")
    count = 0
    for section in sections:
        header, template = section.split("\n", 1)
        expectation, name = header.split(" ", 1)
        template = template.removesuffix("\n")
        for variant in variants:
            source = template
            case = name
            if variant is not None:
                source = source.replace("LONG", "9" * (4096 + variant)).replace("N", str(variant))
                case = f"{name}, variant {variant}"
            scratch.write_text(source, encoding="utf-8")
            result = run_compiler(compiler, "check", str(scratch))
            if expectation == "ok":
                matched = result.returncode == 0 and not result.stdout and not result.stderr
            else:
                matched = matches_diagnostic(result, expectation)
            if not matched:
                raise ValueError(
                    f"{filename}, {case}: expected {expectation}, "
                    f"got status {result.returncode}\n{result.stdout}{result.stderr}"
                )
            count += 1
    return count


def check_formatter(compiler, scratch):
    originals = (CORPUS / "bootstrap.pleb.txt").read_bytes().split(b"\n=== ")[1:]
    formatted = (CORPUS / "bootstrap-formatted.pleb.txt").read_bytes().split(b"\n=== ")[1:]
    if len(originals) != 100 or len(formatted) != len(originals):
        raise ValueError("formatter corpus must have 100 input and output sections")
    for original, expected in zip(originals, formatted, strict=True):
        name, source = original.split(b"\n", 1)
        expected_name, output = expected.split(b"\n", 1)
        case = name.decode("utf-8")
        if name != expected_name:
            raise ValueError(f"formatter output fixture is misordered at {case}")
        scratch.write_bytes(source)
        for attempt in ("format", "format again"):
            result = run_compiler(compiler, "fmt", str(scratch))
            if result.returncode != 0 or result.stdout or result.stderr:
                raise ValueError(
                    f"{case}: {attempt} returned {result.returncode}\n"
                    f"{result.stdout}{result.stderr}"
                )
            if scratch.read_bytes() != output:
                raise ValueError(f"{case}: {attempt} differed from the expected formatter output")
    return len(originals)


def check_native_streams(compiler, root):
    source = root / "native-streams.pleb"
    source.write_bytes((CORPUS / source.name).read_bytes())
    executable = root / "native-streams"
    build = run_compiler(compiler, "build", source.name, "-o", executable.name, cwd=root)
    if (build.returncode, build.stdout, build.stderr) != (0, "", ""):
        raise ValueError(f"native stream fixture failed to build: {build!r}")

    for marker, status, message in (("+", 0, ""), ("?", 1, "\n"), ("!", 1, "rejected λ\n")):
        data = f"{marker}left\r\nλ\0right".encode("utf-8")
        (root / "input").write_bytes(data)
        result = run_compiler(executable, cwd=root, text=False)
        expected = (status, data + b"\n", ("status α\n" + message).encode("utf-8"))
        actual = (result.returncode, result.stdout, result.stderr)
        if actual != expected:
            raise ValueError(
                f"native stream fixture for {marker!r}: expected {expected!r}, got {actual!r}"
            )


def check_standard_library(compiler, root):
    entry = root / "stdlib-laws.pleb"
    entry.write_bytes((CORPUS / entry.name).read_bytes())
    laws = root / "laws.pleb"
    library = (CORPUS.parent.parent / "std" / "list.pleb").read_bytes()
    laws.write_bytes(library)
    executable = root / "stdlib-ok"
    result = run_compiler(compiler, "build", entry.name, "-o", executable.name, cwd=root)
    if (result.returncode, result.stdout, result.stderr) != (0, "", ""):
        raise ValueError(f"standard-library law fixture failed to build: {result!r}")
    result = run_compiler(executable, cwd=root)
    if (result.returncode, result.stdout, result.stderr) != (0, "42\n", ""):
        raise ValueError(f"standard-library law fixture failed to run: {result!r}")

    # The public CLI verifies its embedded library as-is. Use a project
    # dependency to exercise rejected versions of the same law on the build path.
    verified = b"sum(empty_ints()) == 0"
    if library.count(verified) != 1:
        raise ValueError("could not identify the standard-library empty-sum law")
    for name, replacement, diagnostic in (
        ("false", b"sum(empty_ints()) == 1", "E205@10:1:3"),
        ("malformed", b"sum(empty_ints()) == )", "E302@11:26:1"),
    ):
        laws.write_bytes(library.replace(verified, replacement, 1))
        rejected = root / f"stdlib-{name}"
        result = run_compiler(compiler, "build", entry.name, "-o", rejected.name, cwd=root)
        if not matches_diagnostic(result, diagnostic, laws.name):
            raise ValueError(
                f"standard-library {name} law fixture expected {diagnostic}, got {result!r}"
            )
        if rejected.exists() or rejected.is_symlink():
            raise ValueError(f"build emitted an executable for a {name} standard-library law")

    result = run_compiler(compiler, "check", "--std", cwd=root)
    if (result.returncode, result.stdout, result.stderr) != (0, "", ""):
        raise ValueError(f"check --std returned {result.returncode}\n{result.stdout}{result.stderr}")


def check_tooling(compiler, root):
    project = root / "my-app"
    dependency = root / "utilities"
    cache = root / "cache"

    def require(*arguments, where=project, environment=None, status=0, output=None, error=None):
        result = run_compiler(compiler, *arguments, cwd=where, env=environment)
        matched_output = output is None or result.stdout == output
        matched_error = not result.stderr if error is None else error in result.stderr
        if result.returncode != status or not matched_output or not matched_error:
            raise ValueError(
                f"tooling {arguments}: expected status {status}, got {result.returncode}\n"
                f"{result.stdout}{result.stderr}"
            )
        return result.stdout

    require("init", project.name, where=root)
    scaffold = {
        name: (project / name).read_bytes()
        for name in ("pleb.toml", "main.pleb", "lib.pleb")
    }
    require("run", "main.pleb", output="Hello, world.\n")
    require("init", project.name, where=root, status=1, output="", error="pleb.toml")
    if any((project / name).read_bytes() != source for name, source in scaffold.items()):
        raise ValueError("re-running init modified the existing project")

    arguments = project / "arguments.pleb"
    arguments.write_text(
        "import std/io\nimport std/process\n\n"
        "func main() err {\n"
        "    args, problem := process::args()\n"
        "    if problem != noerr { return problem }\n"
        '    if args.len() != 3 { return error("expected three arguments") }\n'
        '    return io::print(args[0].clone() + "|" + args[1].clone() + "|" + args[2].clone())\n'
        "}\n",
        encoding="utf-8",
    )
    require("run", arguments.name, "--literal", "", "λ", output="--literal||λ\n")
    require(
        "run", arguments.name, "only-one", status=1, output="",
        error="expected three arguments",
    )

    dependency.mkdir()
    (project / "pleb.toml").write_text(
        '[package]\nname = "my_app"\nversion = "0.1.0"\n[deps]\n'
        'util = { path = "../utilities" }\n',
        encoding="utf-8",
    )
    (dependency / "pleb.toml").write_text('[package]\nname = "utilities"\n', encoding="utf-8")
    numbers = dependency / "numbers.pleb"
    numbers.write_text(
        '# fixed value < 50\nfunc answer() int { return 42 }\n'
        "law stable { answer() == 42 }\nproof { done }\n",
        encoding="utf-8",
    )
    main = project / "main.pleb"
    main.write_text(
        "import std/io\nimport util/numbers\n"
        "func main() err { return io::print(numbers::answer().to_str()) }\n",
        encoding="utf-8",
    )
    test_file = project / "answers_test.pleb"
    test_file.write_text(
        'import util/numbers\nfunc test_answer() err {\n'
        '    if numbers::answer() != 42 { return error("wrong answer") }\n'
        '    return noerr\n}\n',
        encoding="utf-8",
    )
    require("check", main.name, output="")
    require("fmt", main.name, output="")
    require("run", main.name, output="42\n")
    for executable, options in (
        ("main", ()),
        ("debug-app", ("-O0", "-g", "-o", "debug-app")),
        ("optimized-app", ("-O1", "-o", "optimized-app")),
        ("optimized-high", ("-O2", "-o", "optimized-high")),
    ):
        require("build", main.name, *options, output="")
        application = run_compiler(project / executable, cwd=project)
        if (application.returncode, application.stdout, application.stderr) != (0, "42\n", ""):
            raise ValueError(f"built project executable {executable} failed: {application!r}")
    passing = require("test")
    if "PASS  test_answer" not in passing or "1 passed, 0 failed" not in passing:
        raise ValueError(f"test command returned unexpected results: {passing}")
    failing = project / "failure_test.pleb"
    failing.write_text(
        'func test_failure() err { return error("intentional failure") }\n',
        encoding="utf-8",
    )
    failure = require("test", failing.name, status=1)
    if "FAIL  test_failure: intentional failure" not in failure or "0 passed, 1 failed" not in failure:
        raise ValueError(f"test command returned unexpected failure results: {failure}")
    require("doc", main.name, "-o", "doc/index.html")
    documentation = (project / "doc" / "index.html").read_text(encoding="utf-8")
    if "fixed value &lt; 50" not in documentation or "law stable" not in documentation:
        raise ValueError("documentation omitted the dependency's escaped comment or law")

    (project / "alias").symlink_to("../utilities/numbers.pleb")
    main_source = main.read_bytes()
    dependency_source = numbers.read_bytes()
    for destination in (main.name, "../utilities/numbers.pleb", "alias"):
        require(
            "build", main.name, "-o", destination, status=1, output="",
            error="would replace source file",
        )
        if (
            not (project / "alias").is_symlink()
            or main.read_bytes() != main_source
            or numbers.read_bytes() != dependency_source
        ):
            raise ValueError(f"build modified a source or its symlink through {destination}")

    numbers.write_bytes(dependency_source.replace(b"answer() == 42", b"answer() == 43"))
    require("build", main.name, "-o", "bad-proof", status=1, output="", error="error E205:")
    if (project / "bad-proof").exists():
        raise ValueError("build emitted an executable for a rejected proof")

    vendor = root / "vendor"
    vendor.mkdir()
    (vendor / "values.pleb").write_text("func number() int { return 42 }\n", encoding="utf-8")
    (vendor / "ops.pleb").write_text(
        "import values\nfunc answer() int { return values::number() }\n", encoding="utf-8"
    )
    library_main = root / "library.pleb"
    library_main.write_text(
        "import std/io\nimport ops\nfunc main() err { return io::print(ops::answer().to_str()) }\n",
        encoding="utf-8",
    )
    require("build", library_main.name, "-l", vendor.name, "-o", "library", where=root, output="")
    environment = {"PLEB_CACHE_DIR": str(cache), "PLEB_PATH": str(vendor)}
    require("check", library_main.name, where=root, environment=environment, output="")
    entries = {entry.name for entry in cache.iterdir() if entry.is_file()}
    if not entries:
        raise ValueError("check did not create a cache entry")
    require("check", library_main.name, where=root, environment=environment, output="")
    if {entry.name for entry in cache.iterdir() if entry.is_file()} != entries:
        raise ValueError("rechecking an unchanged project did not reuse the cache entry")
    (vendor / "values.pleb").write_text('func number() int { return "wrong" }\n', encoding="utf-8")
    require(
        "check", library_main.name, where=root, environment=environment,
        status=1, output="", error="values.pleb:1:",
    )


def expect_check_ok(compiler, scratch, source, label):
    scratch.write_text(source, encoding="utf-8")
    result = run_compiler(compiler, "check", str(scratch))
    if result.returncode != 0 or result.stdout or result.stderr:
        raise ValueError(
            f"{label}: expected ok, got status {result.returncode}\n{result.stdout}{result.stderr}"
        )


def expect_check_error(compiler, scratch, source, code, label, contains=None, prefix=None):
    scratch.write_text(source, encoding="utf-8")
    result = run_compiler(compiler, "check", str(scratch))
    if (
        result.returncode != 1
        or result.stdout
        or f"error {code}:" not in result.stderr
        or (contains is not None and contains not in result.stderr)
        or (prefix is not None and not result.stderr.startswith(prefix))
    ):
        raise ValueError(
            f"{label}: expected {code}, got status {result.returncode}\n{result.stdout}{result.stderr}"
        )


def expect_format(compiler, scratch, source, label):
    scratch.write_text(source, encoding="utf-8")
    result = run_compiler(compiler, "fmt", str(scratch))
    if result.returncode != 0 or result.stdout or result.stderr:
        raise ValueError(
            f"{label}: fmt returned {result.returncode}\n{result.stdout}{result.stderr}"
        )
    return scratch.read_text(encoding="utf-8")


def check_bootstrap_edge_cases(compiler, scratch):
    # Canonical spacing and import/item ordering.
    formatted = expect_format(
        compiler,
        scratch,
        "import other/math\nimport std/io\nimport config\n\n"
        "func main() err { return noerr }\nconst x=1+2*3\nstruct User { id:int, name:str, }\n",
        "canonical_spacing_and_order",
    )
    expected = (
        "import std/io\n\nimport config\n\nimport other/math\n\n"
        "const x = 1 + 2 * 3\n\nstruct User {\n    id:   int,\n    name: str,\n}\n\n"
        "func main() err { return noerr }\n"
    )
    if formatted != expected:
        raise ValueError(f"canonical_spacing_and_order mismatch:\n{formatted!r}")

    # Syntax diagnostics include span and suggestion.
    for source, code, column in (
        ('const x = "open\n', "E301", 11),
        ("const x = 0x\n", "E305", 11),
        ("const\tx = 1\n", "E306", 6),
        ("struct U { x: int, x: int, }\n", "E304", 20),
        ("func f() { f () }\n", "E306", 14),
        ("func f() { f() g() }\n", "E302", 16),
        ("const x = 🐦\n", "E302", 11),
    ):
        scratch.write_text(source, encoding="utf-8")
        result = run_compiler(compiler, "check", str(scratch))
        want_prefix = f"{scratch}:1:{column}:"
        if (
            result.returncode != 1
            or result.stdout
            or f"error {code}:" not in result.stderr
            or not result.stderr.startswith(want_prefix)
            or "   = " not in result.stderr
        ):
            raise ValueError(f"syntax diagnostic {source!r}: got {result!r}")

    # Comments and CRLF normalization.
    formatted = expect_format(
        compiler,
        scratch,
        "  # heading\r\n\r\nfunc f() {\r\n\r\n  x:=1 # keep me  \r\n\r\n\r\n  f(x)\r\n\r\n}\r\n",
        "comments_and_crlf",
    )
    expected = "# heading\n\nfunc f() {\n    x := 1  # keep me\n\n    f(x)\n}\n"
    if formatted != expected:
        raise ValueError(f"comments_and_crlf mismatch:\n{formatted!r}")

    # Deeply nested input yields E302.
    expect_check_error(
        compiler, scratch, f"const x = {'(' * 5000}1{')' * 5000}\n", "E302", "deeply_nested_input"
    )

    # Wrapping an existing continuation keeps its base indentation.
    comment = "long" * 30
    wrapped = expect_format(
        compiler,
        scratch,
        f"func f() {{\n    left + # first break\n    middle + 1 # {comment}\n}}\n",
        "continuation_wrap",
    )
    if "\n            middle +\n            1  #" not in wrapped:
        raise ValueError(f"continuation_wrap mismatch:\n{wrapped!r}")
    if expect_format(compiler, scratch, wrapped, "continuation_wrap_idempotent") != wrapped:
        raise ValueError("continuation_wrap not idempotent")

    # Tuple projection chains survive formatting.
    tuples = expect_format(
        compiler, scratch, "func first(p: ((int, int), int)) int { return p.0 .1 }", "tuple_chain"
    )
    if "p.0.1" not in tuples or expect_format(compiler, scratch, tuples, "tuple_chain_2") != tuples:
        raise ValueError(f"tuple_chain mismatch:\n{tuples!r}")
    expect_check_ok(compiler, scratch, "const fraction = .25 + 1.25\n", "leading_dot_float")

    # Single ampersands and numeric selectors stay distinct.
    amps = expect_format(
        compiler,
        scratch,
        "const field = true . 0\nconst number_projection = 0 .1\n"
        "const borrowed = & &place\ntype Nested = & &int\n",
        "ampersands_and_selectors",
    )
    if (
        "true.0" not in amps
        or "0 .1" not in amps
        or "& &place" not in amps
        or expect_format(compiler, scratch, amps, "ampersands_and_selectors_2") != amps
    ):
        raise ValueError(f"ampersands_and_selectors mismatch:\n{amps!r}")


def check_type_edge_cases(compiler, scratch):
    json_src = (
        "import std/json\n"
        "func tag(x: json) int { return match x {\n"
        "    jnull => 0, jbool(b) => 1, jnum(n) => 2, jstr(s) => 3, jarr(a) => 4, jobj(o) => 5,\n"
        "} }\n"
    )
    expect_check_ok(compiler, scratch, json_src, "json_exhaustive")
    expect_check_error(
        compiler, scratch, json_src.replace("jobj(o) => 5,", ""), "E013", "json_non_exhaustive"
    )
    expect_check_error(
        compiler, scratch, 'func f() int {\n    return "bad"\n}\n',
        "E001", "type_error_location", prefix=f"{scratch}:2:12:",
    )

    for source in (
        "func divide(x: int) int { return 1 / x }",
        "func divide(x: int) (int, err) { return 1 / x, noerr }",
        "const zero = 1 / -0",
        "func remainder(x: byte) byte { return x % 0x00 }",
        "func divide(x: int) int {\n if x != 0 {\n x = 0\n return 1 / x\n }\n return 0\n }",
        "func divide(x: int) int {\n if x != 0 {\n x := 0\n return 1 / x\n }\n return 0\n }",
        "func divide(x: int) int {\n if x != 0 {}\n return 1 / x\n }",
        "func divide(x: int) int {\n if x == 0 { return 1 / x }\n return 0\n }",
        "func divide(x: int) int {\n if x == 0 { return 0 }\n for {\n x = 0\n break\n }\n return 1 / x\n }",
        "func touch(x: &mut int) {}\nfunc divide(x: int) int {\n if x == 0 { return 0 }\n touch(&mut x)\n return 1 / x\n }",
    ):
        expect_check_error(compiler, scratch, source, "E014", f"div_reject:{source}")
    for source in (
        "const two = 0x2\nconst half = 8 / two",
        "func divide(x: int) int {\n if 0 == x { return 0 }\n return 1 / x\n }",
        "func divide(x: int) int { return if x > 0 { 1 / x } else { 0 } }",
        "func divide(x: int) bool { return x == 0 || 1 / x == 1 }",
        "func divide(x: int) int {\n y := 2\n return x / -y\n }",
        "func divide(x: byte) byte {\n if x != 0x00 { return 0xff % x }\n return 0x00\n }",
        "func divide(x: float) float { return 1.0 / x }",
    ):
        expect_check_ok(compiler, scratch, source, f"div_accept:{source}")

    enabled = "func enabled() bool { return true }\n"
    for source in (
        "func divide(x: int) int {\n if x != 0 && enabled() { return 6 / x }\n return 0\n }",
        "func divide(x: int) int {\n if x == 0 || enabled() { return 0 }\n return 6 / x\n }",
        "func divide(x: int) int { return if !(x == 0 || enabled()) { 6 / x } else { 0 } }",
        "func divide(x: int) bool { return (x != 0 && enabled()) && 6 / x == 1 }",
    ):
        expect_check_ok(compiler, scratch, enabled + source, f"compound_ok:{source}")
    touch = "func touch(x: &mut int) bool { return true }\n"
    for source in (
        "func divide(x: int) int {\n if x != 0 && touch(&mut x) { return 6 / x }\n return 0\n }",
        "func divide(x: int) int {\n if x == 0 || touch(&mut x) { return 0 }\n return 6 / x\n }",
        "func divide(x: int) int {\n if x != 0 || touch(&mut x) { return 6 / x }\n return 0\n }",
    ):
        expect_check_error(compiler, scratch, touch + source, "E014", f"compound_err:{source}")
    expect_check_ok(
        compiler, scratch,
        touch + "func divide(x: int) int {\n if touch(&mut x) && x != 0 { return 6 / x }\n return 0\n }",
        "compound_touch_then_check",
    )

    expect_check_ok(
        compiler, scratch, "func f(x: opt<int>) int { return if x.is_some { x.value } else { 0 } }",
        "opt_guarded",
    )
    expect_check_error(
        compiler, scratch, "func f(x: opt<int>) int { return x.value }", "E001", "opt_unguarded"
    )
    expect_check_error(
        compiler, scratch,
        "func f(x: opt<int>) int {\n if x.is_some {\n x = opt.none\n return x.value\n }\n return 0\n }",
        "E001", "opt_reassigned",
    )

    for source in (
        "func f(x: &mut int) {}\nfunc g(x: &int) { f(x) }",
        "func f(x: &int) int { return x }",
        "struct Box { value: int, }\nfunc f(x: &int) Box { return Box{value: x} }",
        "func f(x: int) list<int> { return [&x] }",
    ):
        expect_check_error(compiler, scratch, source, "E001", f"ownership_stub:{source}")

    shadowed_opt = (
        "func sample() int {\n"
        "    outer := opt.some(5)\n"
        "    nested: opt<opt<int>> = opt.some(opt.none)\n"
        "    if outer.is_some {\n"
        "        return case nested { none => 0, some(outer) => outer.value, }\n"
        "    }\n"
        "    return 0\n"
        "}\n"
    )
    expect_check_error(compiler, scratch, shadowed_opt, "E001", "opt_shadowed_binding")
    expect_check_ok(
        compiler, scratch,
        shadowed_opt.replace(
            "some(outer) => outer.value",
            "some(outer) => if outer.is_some { outer.value } else { 0 }",
        ),
        "opt_shadowed_guarded",
    )
    expect_check_ok(
        compiler, scratch,
        "func sample() int {\n    outer := opt.some(5)\n    if outer.is_some {\n"
        "        if true { outer: opt<int> = opt.none }\n        return outer.value\n    }\n    return 0\n}\n",
        "opt_inner_shadow_restores",
    )

    shadowed_none = (
        "struct Holder { none: opt<int>, }\n"
        "func sample() int {\n"
        "    value: opt<int> = opt.none\n"
        "    opt := Holder{none: opt.some(42)}\n"
        "    if value != opt.none {\n        return value.value\n    }\n"
        "    return 0\n}\n"
    )
    expect_check_error(
        compiler, scratch, shadowed_none, "E001", "opt_shadowed_none",
        contains="option value may be absent",
    )
    builtin_none = shadowed_none.replace("    opt := Holder{none: opt.some(42)}\n", "")
    expect_check_ok(compiler, scratch, builtin_none, "opt_builtin_none_dot")
    expect_check_ok(
        compiler, scratch, builtin_none.replace("!= opt.none", "!= opt::none"),
        "opt_builtin_none_colons",
    )

    # Host imports are internal, direct send-after-close is E037.
    expect_check_error(
        compiler, scratch, 'import host/io\nfunc main() err { return io::print("hello") }\n',
        "E007", "host_import_rejected",
    )
    expect_check_error(
        compiler, scratch,
        "import std/sync\nfunc main() err {\n    ch := sync::channel<int>(1)\n"
        "    e := ch.close()\n    if e != noerr { return e }\n    return ch.send(1)\n}\n",
        "E037", "direct_send_after_close",
    )


def check_ownership_edge_cases(compiler, scratch):
    capped = (
        "func take_int(a: &mut int) {}\n"
        "func take_tuple(b: &mut (((((((((((((((((((int, int), int), int), int), int), int), "
        "int), int), int), int), int), int), int), int), int), int), int), int), int)) {}\n"
        "func main() err {\n"
        "    x := ((((((((((((((((((((1, 2), 0), 0), 0), 0), 0), 0), 0), 0), 0), 0), 0), 0), "
        "0), 0), 0), 0), 0), 0), 0)\n"
        "    r := &mut x.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0\n"
        "    r2 := &mut r.0\n"
        "    r3 := &mut r2.1\n"
        "    s := &mut x.0\n"
        "    take_tuple(s)\n"
        "    take_int(r3)\n"
        "    return noerr\n}\n"
    )
    expect_check_error(compiler, scratch, capped, "E031", "capped_loan_path")


def check_control_edge_cases(compiler, scratch):
    prelude = (
        "import std/io\n\n"
        "func step(x: int) (int, err) {\n"
        '    if x < 0 { return x, error("negative input") }\n'
        "    return x + 1, noerr\n}\n\n"
        "func report(x: int) err { return io::print(x.to_str()) }\n"
    )
    lines = [
        prelude,
        "func main() err {",
        "    initial, start := join(step, step)(0)",
        "    if start != noerr { return start }",
    ]
    prev = "initial"
    for index in range(198):
        name = f"value{index}"
        lines.append(f"    {name}, err{index} := step({prev})")
        lines.append(f"    if err{index} != noerr {{\n        return err{index}\n    }}\n")
        prev = name
    lines.append(f"    return report({prev})\n}}\n")
    source = "\n".join(lines)
    if len(source.splitlines()) < 1000:
        raise ValueError("large fallibility corpus unexpectedly short")
    expect_check_ok(compiler, scratch, source, "large_fallibility_corpus")
    for old, new, code in (
        ("if start != noerr { return start }", "# drop initial error", "E005"),
        ("if err100 != noerr {", "if false {", "E005"),
        ("return x + 1, noerr", "return x + 1", "E006"),
        ("return report(value197)", "report(value197)\n    return noerr", "E005"),
        ("return report(value197)", "return report(value197)\n    return noerr", "E101"),
        ("join(step, step)(0)", "join(step, report)(0)", "E001"),
        ("func main() err", "func main(x: int) err", "E006"),
    ):
        expect_check_error(compiler, scratch, source.replace(old, new, 1), code, f"fallibility:{old}")

    # check -v exposes join expansion.
    scratch.write_text(
        prelude + "\nfunc f(x: int) (int, err) { return join(step, step)(x) }\n",
        encoding="utf-8",
    )
    verbose = run_compiler(compiler, "check", "-v", str(scratch))
    if (
        verbose.returncode != 0
        or verbose.stderr
        or "value1, err1 := step(input)" not in verbose.stdout
        or "if err1 != noerr { return value1, err1 }" not in verbose.stdout
        or "value2, err2 := step(value1)" not in verbose.stdout
    ):
        raise ValueError(f"check -v join expansion failed: {verbose!r}")


VALID_PROOF_MODULES = (
    (
        "max_commutes",
        "func max(a: int, b: int) int { return if a >= b { a } else { b } }\n"
        "law max_commutes {\n    for a: int, b: int: max(a, b) == max(b, a)\n}\n"
        "proof {\n    case a >= b { done }\n    case b > a { done }\n}\n",
    ),
    (
        "invert_twice",
        "func transport(a: bool) bool {\n    if a { return true }\n    return false\n}\n"
        "law invert_twice {\n    for b: bool: transport(!(!b)) == b\n}\n"
        "proof {\n    cases b {\n        case false { done }\n        case true { done }\n    }\n}\n",
    ),
    (
        "length_additive",
        "law length_additive {\n    for xs: list<int>, ys: list<int>: (xs + ys).len() == xs.len() + ys.len()\n}\n"
        "proof {\n    induct xs {\n        case nil { done }\n"
        "        case cons(head, tail) {\n            ih(tail)\n            done\n        }\n    }\n}\n",
    ),
    (
        "self_difference",
        "law self_difference {\n    for x: int: x - x == 0\n}\n"
        "proof {\n    induct x {\n        case zero { done }\n"
        "        case positive(predecessor) {\n            ih(predecessor)\n            done\n        }\n"
        "        case negative(predecessor) {\n            ih(predecessor)\n            done\n        }\n    }\n}\n",
    ),
    (
        "choice_cases_and_induct",
        "choice Chain { end, link(Chain), }\n"
        "func unfold(c: Chain) Chain {\n    return case c { end => Chain.end, link(prior) => Chain.link(prior), }\n}\n"
        "law unfold_chain {\n    for c: Chain: unfold(c) == c\n}\n"
        "proof {\n    cases c {\n        case end { done }\n        case link(previous) { done }\n    }\n}\n"
        "law chain_reflexive {\n    for c: Chain: c == c\n}\n"
        "proof {\n    induct c {\n        case end { done }\n"
        "        case link(previous) {\n            ih(previous)\n            done\n        }\n    }\n}\n",
    ),
    (
        "previously_proved_lemma",
        "law add_commutes {\n    for x: int, y: int: x+y == y+x\n}\nproof { done }\n"
        "law one_commutes {\n    for n: int: n+1 == 1+n\n}\nproof {\n    add_commutes(n, 1)\n    done\n}\n",
    ),
    ("short_circuit_or_true", "law safe { (true || 1 / 0 == 0) == true }\nproof { done }\n"),
    ("short_circuit_and_false", "law safe { (false && 1 / 0 == 0) == false }\nproof { done }\n"),
    ("guarded_or_div", "law guarded { for x: int: (x == 0 || 1 / x == 1 / x) == true }\nproof { done }\n"),
    ("guarded_and_div", "law guarded { for x: int: (x != 0 && 1 / x == 1 / x) == (x != 0) }\nproof { done }\n"),
    (
        "auto_clamp_elided",
        "func clamp_a(x: int, lo: int, hi: int) int {\n"
        "    if lo > hi { return lo }\n"
        "    if x < lo { return lo }\n"
        "    if x > hi { return hi }\n"
        "    return x\n"
        "}\n"
        "law clamp_in_bounds(x: int, lo: int, hi: int) {\n"
        "    if lo <= hi { clamp_a(x, lo, hi) >= lo && clamp_a(x, lo, hi) <= hi } else { true }\n"
        "}\n",
    ),
    (
        "auto_explicit_tactic",
        "func max_a(a: int, b: int) int { return if a >= b { a } else { b } }\n"
        "law max_a_comm(a: int, b: int) { max_a(a, b) == max_a(b, a) }\n"
        "proof { auto }\n",
    ),
    (
        "auto_choice_cases",
        "choice Mode { idle, run, stop, }\n"
        "func mode_code(m: Mode) int { return case m { idle => 0, run => 1, stop => 2, } }\n"
        "law mode_code_bounded(m: Mode) { mode_code(m) >= 0 && mode_code(m) <= 2 }\n",
    ),
    (
        "auto_zero_args",
        "law one_plus_one() { 1 + 1 == 2 }\n",
    ),
)


def check_proof_edge_cases(compiler, scratch):
    for label, source in VALID_PROOF_MODULES:
        expect_check_ok(compiler, scratch, source, f"proof:{label}")

    expect_check_error(
        compiler, scratch, "law unsafe { (false || 1 / 0 == 0) == true }\nproof { done }\n",
        "E208", "proof_unsafe_or",
    )
    expect_check_error(
        compiler, scratch,
        "const k = 0\nchoice Box { box(int), }\n"
        "func unbox(b: Box) int { return case b { box(v) => v, } }\n"
        "law bad { for b: Box: unbox(b) == k }\n"
        "proof { cases b { case box(k) { done } } }\n"
        "func main() err { return noerr }\n",
        "E206", "proof_case_binder_shadows_const",
    )
    expect_check_error(
        compiler, scratch, "law false_elided(x: int) { x == x + 1 }\n",
        "E204", "proof_false_elided",
    )
    expect_check_error(
        compiler, scratch, "law false_auto(x: int) { x == x + 1 }\nproof { auto }\n",
        "E205", "proof_false_auto",
    )


def check_tooling_edge_cases(compiler, root):
    # Version output includes compiler version, target, and 64-hex hash.
    version = run_compiler(compiler, "--version", cwd=root)
    if (
        version.returncode != 0
        or version.stderr
        or "pleb " not in version.stdout
        or not re.search(r"target: (linux|macos|windows)-(x86_64|aarch64)", version.stdout)
        or not re.search(r"compiler hash: [0-9a-f]{64}", version.stdout)
    ):
        raise ValueError(f"--version output invalid: {version!r}")

    # Cyclic imports and callback cycle E106.
    cycles = root / "cycles"
    cycles.mkdir()
    app = cycles / "app.pleb"
    lib = cycles / "lib.pleb"
    app.write_text("import lib\nfunc main() err { return noerr }\n", encoding="utf-8")
    lib.write_text("import app\n", encoding="utf-8")
    result = run_compiler(compiler, "check", app.name, cwd=cycles)
    if result.returncode != 1 or "cyclic imports" not in result.stderr:
        raise ValueError(f"cyclic imports not rejected: {result!r}")

    lib.write_text("func apply(f: func() int) int { return f() }\n", encoding="utf-8")
    app.write_text("import lib\nfunc recurse() int { return lib::apply(recurse) }\n", encoding="utf-8")
    result = run_compiler(compiler, "check", app.name, cwd=cycles)
    if result.returncode != 1 or "E106" not in result.stderr:
        raise ValueError(f"callback cycle not rejected: {result!r}")

    # Void test functions pass under pleb test.
    void_test = cycles / "void_test.pleb"
    void_test.write_text("func test_void() {}\n", encoding="utf-8")
    result = run_compiler(compiler, "test", void_test.name, cwd=cycles)
    if result.returncode != 0 or "PASS  test_void" not in result.stdout or "1 passed, 0 failed" not in result.stdout:
        raise ValueError(f"void test failed: {result!r}")

    # Unified pleb test prints PROVED laws alongside PASS tests.
    unified_test = cycles / "unified_test.pleb"
    unified_test.write_text(
        "func sq(n: int) int { return n * n }\n"
        "law sq_sym(a: int) { sq(a) == a * a }\n"
        "func test_sq_sample() {}\n",
        encoding="utf-8",
    )
    ures = run_compiler(compiler, "test", unified_test.name, cwd=cycles)
    if (
        ures.returncode != 0
        or "PROVED  sq_sym" not in ures.stdout
        or "PASS  test_sq_sample" not in ures.stdout
        or "1 laws proved, 1 passed, 0 failed" not in ures.stdout
    ):
        raise ValueError(f"unified pleb test failed: {ures!r}")


def check_native_runtime(compiler, root):
    def run_prog(name, source, expected_out="", expected_err="", expected_status=0, args=(), build_flags=()):
        src = root / f"{name}.pleb"
        exe = root / f"{name}.bin"
        src.write_text(source, encoding="utf-8")
        built = run_compiler(compiler, "build", src.name, "-o", exe.name, *build_flags, cwd=root)
        if built.returncode != 0 or built.stdout or built.stderr:
            raise ValueError(f"native {name} build failed: {built!r}")
        res = run_compiler(exe, *args, cwd=root)
        if (res.returncode, res.stdout, res.stderr) != (expected_status, expected_out, expected_err):
            raise ValueError(
                f"native {name}: expected ({expected_status}, {expected_out!r}, {expected_err!r}), "
                f"got ({res.returncode}, {res.stdout!r}, {res.stderr!r})"
            )

    def run_err_contains(name, source, needle):
        src = root / f"{name}.pleb"
        exe = root / f"{name}.bin"
        src.write_text(source, encoding="utf-8")
        built = run_compiler(compiler, "build", src.name, "-o", exe.name, cwd=root)
        if built.returncode != 0 or built.stdout or built.stderr:
            raise ValueError(f"native {name} build failed: {built!r}")
        res = run_compiler(exe, cwd=root)
        if res.returncode != 1 or needle not in res.stderr:
            raise ValueError(f"native {name}: expected status 1 containing {needle!r}, got {res!r}")

    # 1. Exit status and error formatting.
    run_prog(
        "rt_err_fmt",
        'func main() err { return error("bad result: %d", 42) }\n',
        expected_err="bad result: 42\n", expected_status=1,
    )

    # 2. join + arbitrary-precision div/mod.
    join_src = (
        "import std/io\n"
        'func increment(n: int) (int, err) { if n < 0 { return n, error("negative") }\n return n + 1, noerr }\n'
        "func square(n: int) (int, err) { return n * n, noerr }\n"
        "func main() err {\n"
        "    n, e := join(increment, square)(4294967295)\n"
        "    if e != noerr { return e }\n"
        "    q := -100000000000000000001 / 3\n"
        "    r := -100000000000000000001 % 3\n"
        '    return io::print(n.to_str() + " " + q.to_str() + " " + r.to_str())\n}\n'
    )
    run_prog("rt_join", join_src, "18446744073709551616 -33333333333333333333 -2\n")
    run_prog(
        "rt_join_err", join_src.replace("4294967295", "-1"),
        expected_err="negative\n", expected_status=1,
    )

    # 3. Guarded integer division zero.
    div_src = (
        "import std/io\n"
        'func divide(n: int, d: int) (int, int, err) { if d == 0 { return 0, 0, error("zero divisor") }\n'
        " return n / d, n % d, noerr }\n"
        "func main() err {\n    q, r, e := divide(17, 5)\n    if e != noerr { return e }\n"
        '    return io::print(q.to_str() + " " + r.to_str())\n}\n'
    )
    run_prog("rt_div_ok", div_src, "3 2\n")
    run_prog(
        "rt_div_zero", div_src.replace("divide(17, 5)", "divide(17, 0)"),
        expected_err="zero divisor\n", expected_status=1,
    )

    # 4. Compound values, &mut mutation, continue.
    run_prog(
        "rt_compound",
        "import std/io\nstruct Counter { total: int, }\nchoice Amount { empty, integer(int), }\n"
        "func increment(c: &mut Counter) { c.total = c.total + 1 }\n"
        "func recode(x: Amount) int { return case x { empty => 0, integer(value) => value, } }\n"
        "func main() err {\n    c := Counter{total: 0}\n"
        "    for i := 0; i < 4; i = i + 1 { if i != 2 { continue }\n increment(&mut c) }\n"
        "    xs: list<int>\n    xs.push(c.total)\n    xs.push(recode(Amount.integer(9)))\n"
        '    m := map<str, int>{"total": xs.sum()}\n'
        '    return io::print(m["total"].to_str())\n}\n',
        "10\n",
    )

    # 5. Threads and buffered/unbuffered channels + big-int + for-range + all 4 ThreadResult shapes + stress.
    for cap in (0, 2):
        run_prog(
            f"rt_chan_{cap}",
            "import std/io\nimport std/sync\n"
            "func publish(ch: channel<int>, value: int) err {\n"
            "    e := ch.send(value)\n    if e != noerr { return e }\n    return ch.close()\n}\n"
            "func main() err {\n"
            f"    ch := sync::channel<int>({cap})\n"
            "    h := spawn(publish, ch.clone(), 100000000000000000000000000000001)\n"
            "    total := 0\n    for value in ch { total = total + value }\n"
            "    e := h.join()\n    if e != noerr { return e }\n"
            "    return io::print(total.to_str())\n}\n",
            "100000000000000000000000000000001\n",
        )
    run_prog(
        "rt_chan_closed",
        "import std/sync\nfunc main() err {\n    ch := sync::channel<int>(1)\n"
        "    other := ch.clone()\n    e := ch.close()\n    if e != noerr { return e }\n"
        "    return other.send(1)\n}\n",
        expected_err="send on closed channel\n", expected_status=1,
    )
    run_prog(
        "rt_threads_all",
        "import std/io\nimport std/sync\n"
        "func work_void(ch: channel<int>) { e := ch.send(7)\n if e != noerr { return }\n e2 := ch.close()\n if e2 != noerr { return } }\n"
        "func work_val(n: int) int { return n * n }\n"
        "func work_pair(n: int) (int, err) { return n + 100, noerr }\n"
        'func work_err(fail: bool) err { if fail { return error("worker failed") }\n return noerr }\n'
        "func publish_many(ch: channel<int>, lo: int, hi: int) err {\n"
        "    for i := lo; i <= hi; i = i + 1 { e := ch.send(i.clone())\n if e != noerr { return e } }\n    return noerr\n}\n"
        "func main() err {\n"
        "    ch := sync::channel<int>(2)\n    open1 := ch.open()\n    se := ch.send(5)\n    if se != noerr { return se }\n"
        "    open2 := ch.open()\n    ce := ch.close()\n    if ce != noerr { return ce }\n"
        "    open3 := ch.open()\n"
        "    cv := sync::channel<int>(1)\n    hv := spawn(work_void, cv.clone())\n"
        "    vv := 0\n    for x in cv { vv = x }\n    jv := hv.join()\n    if jv != noerr { return jv }\n"
        "    hval := spawn(work_val, 9)\n    val, jval := hval.join()\n    if jval != noerr { return jval }\n"
        "    dup_v, dup_e := hval.join()\n"
        '    if dup_e == noerr { return error("expected double join error") }\n'
        "    hpair := spawn(work_pair, 23)\n    pv, jpair := hpair.join()\n"
        "    if jpair != noerr { return jpair }\n"
        "    herr := spawn(work_err, true)\n    jerr := herr.join()\n"
        '    if jerr == noerr { return error("expected worker err") }\n'
        "    stress := sync::channel<int>(8)\n"
        "    s1 := spawn(publish_many, stress.clone(), 1, 50)\n"
        "    s2 := spawn(publish_many, stress.clone(), 51, 100)\n"
        "    s3 := spawn(publish_many, stress.clone(), 101, 150)\n"
        "    s4 := spawn(publish_many, stress.clone(), 151, 200)\n"
        "    sum := 0\n    for i := 0; i < 200; i = i + 1 { item, re := stress.recv()\n if re != noerr { return re }\n sum = sum + item }\n"
        "    je1 := s1.join()\n    if je1 != noerr { return je1 }\n"
        "    je2 := s2.join()\n    if je2 != noerr { return je2 }\n"
        "    je3 := s3.join()\n    if je3 != noerr { return je3 }\n"
        "    je4 := s4.join()\n    if je4 != noerr { return je4 }\n"
        '    return io::print(open1.to_str() + "|" + open2.to_str() + "|" + open3.to_str() + "|" + '
        'vv.to_str() + "|" + val.to_str() + "|" + dup_e.to_str() + "|" + pv.to_str() + "|" + '
        'jerr.to_str() + "|" + sum.to_str())\n}\n',
        "true|true|false|7|81|thread has already been joined|123|worker failed|20100\n",
    )

    # 6. JSON round-trip and error rejections.
    run_prog(
        "rt_json_ok",
        "import std/io\nimport std/json\nfunc main() err {\n"
        '    parsed, pe := json::parse("{\\"nested\\":[true,null,{\\"unicode\\":\\"\\\\uD83D\\\\uDC26\\",\\"v\\":-2.5e1}]}")\n'
        "    if pe != noerr { return pe }\n"
        "    text, ee := json::stringify(parsed)\n    if ee != noerr { return ee }\n"
        "    return io::print(text)\n}\n",
        '{"nested":[true,null,{"unicode":"🐦","v":-25}]}\n',
    )
    run_err_contains(
        "rt_json_bad",
        'import std/json\nfunc main() err { value, pe := json::parse("[1,]")\n return pe }\n',
        "unexpected closing JSON delimiter",
    )
    for idx, expr in enumerate(("0.0 / 0.0", "1.0 / 0.0", "-1.0 / 0.0")):
        run_err_contains(
            f"rt_json_nf_{idx}",
            f"import std/json\nfunc main() err {{ text, pe := json::stringify(json.jnum({expr}))\n return pe }}\n",
            "non-finite",
        )

    # 7. std/time, std/hash, std/fmt, std/str, and multibyte fmt::pad.
    run_prog(
        "rt_stdlib",
        "import std/fmt\nimport std/hash\nimport std/io\nimport std/str\nimport std/time\n"
        "func main() err {\n"
        '    first := hash::hash_str("repeat")\n    second := hash::hash_str("repeat")\n'
        '    if first != second { return error("hash changed in one process") }\n'
        "    binary := hash::hash_bytes([0x00, 0xff])\n"
        "    count := hash::hash_int(123456789000000000000000000)\n"
        "    nanos, ce := time::now_ns()\n    if ce != noerr { return ce }\n"
        '    if nanos <= 0 { return error("clock unavailable") }\n'
        "    se := time::sleep(time::dur(0, unit.ms))\n    if se != noerr { return se }\n"
        '    text, fe := fmt::sprintf("%s %d", str::join("-", ["a", "b"]), 3)\n'
        "    if fe != noerr { return fe }\n"
        '    pad := fmt::pad("x", 4, "ab") + "|" + fmt::pad("x", 4, "é") + "|" + fmt::pad("x", 1, "ab") + "|" + fmt::pad("x", 4, "")\n'
        '    return io::print(text + "|" + pad)\n}\n',
        "a-b 3|abax|é x|x|x\n",
    )

    # 8. Sort consistency/stability and list::sort_ints.
    run_prog(
        "rt_sort",
        "import std/io\nimport std/list\n"
        "struct Record { key: int, position: int, }\n"
        "func ascending(a: Record, b: Record) int { return a.key - b.key }\n"
        "func always_greater(a: Record, b: Record) int { return 1 }\n"
        "func main() err {\n"
        "    values := [Record{key: 2, position: 0}, Record{key: 1, position: 1}, Record{key: 2, position: 2}]\n"
        "    before := values.to_str()\n"
        "    invalid := values.sort(always_greater)\n"
        '    if invalid == noerr { return error("inconsistent comparator accepted") }\n'
        '    if before != values.to_str() { return error("failed sort changed list") }\n'
        "    first := values.sort(ascending)\n    if first != noerr { return first }\n"
        '    if values[0].position != 1 || values[1].position != 0 || values[2].position != 2 { return error("unstable sort") }\n'
        "    once := values.to_str()\n"
        "    second := values.sort(ascending)\n    if second != noerr { return second }\n"
        '    if once != values.to_str() { return error("consistent sort changed on repetition") }\n'
        "    return io::print(list::sort_ints(list::sort_ints([2, 0, -1, 2])).to_str())\n}\n",
        "[-1, 0, 2, 2]\n",
    )

    # 9. Finite defaults (Chain, A10, A13).
    run_prog(
        "rt_defaults_chain",
        "import std/io\nchoice Chain { link(Chain), end, }\nstruct Wrapper { chain: Chain, }\ntype Wrapped = Wrapper\n"
        'func main() err { value: Wrapped\n return io::print(case value.chain { link(next) => "link", end => "end", }) }\n',
        "end\n",
    )
    expect_check_error(
        compiler, root / "endless.pleb",
        "choice Chain { link(Chain), }\nfunc main() err { value: Chain\n return noerr }\n",
        "E001", "endless_default", contains="finite default",
    )
    a10 = ["import std/io\nstruct A0 { value: int, }"]
    for lvl in range(1, 11):
        a10.append(f"struct A{lvl} {{ left: A{lvl - 1}, right: A{lvl - 1}, }}")
    a10.append("choice Pick { large(A10),")
    for v in range(23):
        a10.append(f"    cycle{v}(Pick),")
    a10.append("}\nfunc main() err { value: Pick\n text := case value { large(t) => \"large\",")
    for v in range(23):
        a10.append(f'    cycle{v}(c) => "other",')
    a10.append("}\n return io::print(text) }\n")
    a10_src = "\n".join(a10)
    run_prog("rt_defaults_a10", a10_src, "large\n")
    run_prog("rt_defaults_a10_fb", a10_src.replace("cycle22(Pick)", "cycle22(int)"), "large\n")

    a13 = ["import std/io\nstruct A0 { value: int, }"]
    for lvl in range(1, 14):
        a13.append(f"struct A{lvl} {{ left: A{lvl - 1}, right: A{lvl - 1}, }}")
    a13.append(
        'choice Pick { large(A13), small(int), }\n'
        'func main() err { value: Pick\n return io::print(case value { large(t) => "large", small(n) => n.to_str(), }) }\n'
    )
    a13_src = "\n".join(a13)
    run_prog("rt_defaults_a13", a13_src, "0\n")
    run_prog("rt_defaults_a13_ok", a13_src.replace("large(A13)", "large(A0)"), "large\n")

    # 10. Reborrow into parent after child's last use.
    run_prog(
        "rt_reborrow",
        "struct Node { children: list<Node>, }\nfunc main() err {\n"
        "    tree := Node{children: [Node{children: [Node{children: []}]}]}\n"
        "    parent := &mut tree\n    child := &mut parent.children[0]\n"
        "    parent = &mut child.children[0]\n    parent.children = []\n    return noerr\n}\n",
        "",
    )

    # 11. Build rejects an invalid law and emits no binary.
    bad_law = root / "bad_law.pleb"
    bad_exe = root / "bad_law.bin"
    bad_law.write_text("func main() err { return noerr }\nlaw invalid { 1 == 2 }\nproof { done }\n", encoding="utf-8")
    res = run_compiler(compiler, "build", bad_law.name, "-o", bad_exe.name, cwd=root)
    if res.returncode != 1 or "E205" not in res.stderr or bad_exe.exists():
        raise ValueError(f"build did not reject invalid law: {res!r}")

    # 12. Floats, fn values in structs, first-class opt.some, host methods.
    run_prog(
        "rt_floats_fns",
        "import std/io\n"
        "struct FnBox { f: func(int) int, }\n"
        "func triple(x: int) int { return x * 3 }\n"
        "func main() err {\n"
        "    fb := FnBox{f: triple}\n"
        "    r1 := fb.f(5)\n"
        "    mk: func(int) opt<int> = opt.some\n"
        "    o := mk(7)\n"
        "    r2 := if o.is_some { o.value } else { 0 }\n"
        '    s := "ABCÉ".to_lower() + "|" + "abcéß".to_upper()\n'
        "    xs := [1, 2, 3, 4, 5]\n"
        "    ev := xs.filter(func(x: int) bool { return x % 2 == 0 })\n"
        "    sq := ev.map(func(x: int) int { return x * x })\n"
        "    tot := sq.reduce(0, func(a: int, b: int) int { return a + b })\n"
        "    h := xs.head()\n"
        "    hv := if h.is_some { h.value } else { -1 }\n"
        '    fstr := (0.1 + 0.2).to_str() + "|" + (0.0 / 0.0).to_str() + "|" + (1.0 / 0.0).to_str() + "|" + (-1.0 / 0.0).to_str()\n'
        '    return io::print(r1.to_str() + "|" + r2.to_str() + "|" + s + "|" + tot.to_str() + "|" + hv.to_str() + "|" + fstr)\n}\n',
        "15|7|abcé|ABCÉSS|20|1|0.30000000000000004|NaN|inf|-inf\n",
    )


def check_native_corpora(compiler, root):
    """Compile and execute all 100 bootstrap cases and all valid type-check cases."""
    batch = root / "native_corpora"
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
    exe = batch / "native_corpora_bin"
    built = run_compiler(compiler, "build", entry.name, "-o", exe.name, cwd=batch)
    if built.returncode != 0 or built.stdout or built.stderr:
        raise ValueError(f"native corpora batch build failed: {built!r}")
    res = run_compiler(exe, cwd=batch)
    if res.returncode != 0 or res.stdout != "Hello, world.\n" or res.stderr:
        raise ValueError(
            f"native corpora batch run failed: status={res.returncode}, "
            f"stdout={res.stdout!r}, stderr={res.stderr!r}"
        )
    return len(units)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("compiler", type=Path)
    compiler = parser.parse_args().compiler.resolve()
    with tempfile.TemporaryDirectory(prefix="pleb-conformance-") as temporary:
        root = Path(temporary).resolve()
        scratch = root / "case.pleb"
        formatter = check_formatter(compiler, scratch)
        check_bootstrap_edge_cases(compiler, scratch)
        types = check_cases(compiler, scratch, "type-check.pleb.txt", 50, range(10))
        check_type_edge_cases(compiler, scratch)
        ownership = check_cases(compiler, scratch, "ownership.pleb.txt", 37)
        check_ownership_edge_cases(compiler, scratch)
        control_flow = check_cases(compiler, scratch, "control-flow.pleb.txt", 31)
        check_control_edge_cases(compiler, scratch)
        proofs = check_cases(compiler, scratch, "invalid-proofs.pleb.txt", 10, range(1, 6))
        check_proof_edge_cases(compiler, scratch)
        check_native_streams(compiler, root)
        check_standard_library(compiler, root)
        check_tooling(compiler, root)
        check_tooling_edge_cases(compiler, root)
        check_native_runtime(compiler, root)
        native_corpora = check_native_corpora(compiler, root)
    print(
        f"Verified {formatter} formatter cases, {types} type cases, {ownership} ownership cases, "
        f"{control_flow} control-flow cases, {proofs} negative proofs, edge cases, "
        f"native streams, native runtime suite, {native_corpora} batched native corpus units, "
        "tooling, and standard-library laws"
    )


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, subprocess.TimeoutExpired) as error:
        raise SystemExit(str(error)) from error
